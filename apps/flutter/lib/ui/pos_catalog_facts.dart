import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'package:material_ui/material_ui.dart';
import 'erp_display.dart';
import 'identity_client.dart';

// Display-only conversion. Prices and posting still belong to the server.
// Six decimal places, never a binary double; a remainder is explicitly marked.
BigInt? _units(Object? value) {
  if (value is! String || !RegExp(r'^-?\d{1,18}(?:\.\d{1,6})?$').hasMatch(value)) return null;
  final negative = value.startsWith('-');
  final parts = (negative ? value.substring(1) : value).split('.');
  final result = BigInt.parse(parts[0]) * BigInt.from(1000000) +
      BigInt.parse((parts.length == 2 ? parts[1] : '').padRight(6, '0'));
  return negative ? -result : result;
}

({String quantity, bool approximate})? posAvailableInSellingUnit(String available, String factor) {
  final stock = _units(available), conversion = _units(factor);
  if (stock == null || conversion == null || conversion <= BigInt.zero) return null;
  final numerator = stock * BigInt.from(1000000);
  final scaled = numerator ~/ conversion;
  final absolute = scaled.abs();
  final fraction = (absolute % BigInt.from(1000000)).toString().padLeft(6, '0')
      .replaceFirst(RegExp(r'0+$'), '');
  return (quantity: '${scaled.isNegative ? '-' : ''}${absolute ~/ BigInt.from(1000000)}'
      '${fraction.isEmpty ? '' : '.$fraction'}', approximate: numerator % conversion != BigInt.zero);
}

class PosCatalogSnapshot {
  final String? unitPrice, available;
  final String priceUnit, stockUnit;
  final bool approximate, stockAllowed;
  final DateTime validUntil;
  const PosCatalogSnapshot({this.unitPrice, this.available, required this.priceUnit,
    required this.stockUnit, required this.approximate, required this.stockAllowed,
    required this.validUntil});
}

class _Record {
  final Map<String, dynamic> data;
  final DateTime validUntil;
  _Record(this.data, this.validUntil);
}
class _Entry {
  final DateTime validUntil;
  final Future<_Record?> result;
  _Entry(this.validUntil, this.result);
}
class _Read {
  final Future<Map<String, dynamic>> Function() load;
  final Completer<_Record?> done = Completer<_Record?>();
  final DateTime validUntil;
  _Read(this.load, this.validUntil);
}

/// One immutable authenticated context. No disk cache, no payment signatures,
/// no mutation, and no fallback from unavailable stock to a fabricated zero.
class PosCatalogReader {
  static const ttl = Duration(seconds: 30);
  static const maxConcurrent = 4;
  static const maxEntries = 128;
  final ErpIdentityClient client;
  final IdentitySession session;
  final String? branch, warehouse, customer, priceList;
  final DateTime Function() now;
  final _cache = LinkedHashMap<String, _Entry>();
  final _waiting = Queue<_Read>();
  int _running = 0;
  bool _closed = false;
  PosCatalogReader({required this.client, required this.session, required this.branch,
    required this.warehouse, required this.customer, required this.priceList,
    DateTime Function()? clock}) : now = clock ?? DateTime.now;

  bool get _authenticated => !_closed && session.expiresAt.isAfter(now());
  bool get canReadPrice => branch != null && session.grants.any((g) =>
    g.permission == 'catalog.read' && (g.branchId == null || g.branchId == branch) &&
    g.warehouseId == null);
  bool get canReadStock => branch != null && warehouse != null && session.grants.any((g) =>
    g.permission == 'inventory.read' && (g.branchId == null || g.branchId == branch) &&
    (g.warehouseId == null || g.warehouseId == warehouse));

  Future<_Record?> _read(String key, Future<Map<String, dynamic>> Function() load) {
    if (!_authenticated) return Future.value(null);
    final time = now();
    final hit = _cache[key];
    if (hit != null && hit.validUntil.isAfter(time)) return hit.result;
    _cache.removeWhere((_, entry) => !entry.validUntil.isAfter(time));
    if (_waiting.length + _running >= maxEntries) return Future.value(null);
    while (_cache.length >= maxEntries) { _cache.remove(_cache.keys.first); }
    final deadline = time.add(ttl);
    final job = _Read(load, deadline);
    _cache[key] = _Entry(deadline, job.done.future);
    _waiting.add(job);
    _pump();
    return job.done.future;
  }
  void _pump() {
    while (!_closed && _running < maxConcurrent && _waiting.isNotEmpty) {
      final job = _waiting.removeFirst();
      _running++;
      unawaited(_run(job));
    }
  }
  Future<void> _run(_Read job) async {
    try {
      if (!_authenticated || !job.validUntil.isAfter(now())) {
        job.done.complete(null);
      } else {
        final result = await job.load();
        job.done.complete(_authenticated && job.validUntil.isAfter(now())
          ? _Record(result, job.validUntil) : null);
      }
    } catch (_) {
      job.done.complete(null);
    } finally {
      _running--;
      _pump();
    }
  }
  void dispose() {
    _closed = true;
    _cache.clear();
    while (_waiting.isNotEmpty) { _waiting.removeFirst().done.complete(null); }
  }

  Future<PosCatalogSnapshot> load(String sku, String product) async {
    final requests = <Future<_Record?>>[
      canReadPrice && customer != null && priceList != null && sku.isNotEmpty && product.isNotEmpty
        ? _read('price:$sku:$product', () async {
            final quote = await client.salesSkuPrice(session.token, branchId: branch!,
              sellSkuId: sku, customerId: customer!, priceListId: priceList!, quantity: '1');
            final price = quote['unitPrice'], unit = quote['unitCode'], factor = quote['conversionToBase'];
            if (quote['sellSkuId'] != sku || quote['productId'] != product ||
                quote['customerId'] != customer || quote['priceListId'] != priceList ||
                quote['quantity'] != '1' || quote['currency'] != 'VND' ||
                price is! String || _units(price) == null || _units(price)! < BigInt.zero ||
                unit is! String || unit.isEmpty || factor is! String ||
                _units(factor) == null || _units(factor)! <= BigInt.zero) {
              throw const FormatException('Unverified POS advisory quote');
            }
            // Deliberately discard priceSignature: this quote cannot settle a basket.
            return {'price': price, 'unit': unit, 'factor': factor};
          }) : Future.value(null),
      canReadStock && product.isNotEmpty
        ? _read('stock:$product', () async {
            final result = await client.inventoryStockScopes(session.token,
              branchId: branch!, warehouseId: warehouse!, productId: product);
            final stock = result['stock'];
            if (stock is! Map || _units(stock['available']) == null) {
              throw const FormatException('Unverified warehouse availability');
            }
            return {'available': stock['available']};
          }) : Future.value(null),
    ];
    final values = await Future.wait(requests);
    final price = _authenticated ? values[0] : null;
    final stock = _authenticated ? values[1] : null;
    var until = now().add(ttl);
    for (final value in [price, stock]) {
      if (value != null && value.validUntil.isBefore(until)) until = value.validUntil;
    }
    if (session.expiresAt.isBefore(until)) until = session.expiresAt;
    final available = stock?.data['available'] as String?;
    final factor = price?.data['factor'] as String?;
    final conversion = available != null && factor != null
      ? posAvailableInSellingUnit(available, factor) : null;
    return PosCatalogSnapshot(unitPrice: price?.data['price'] as String?,
      available: conversion?.quantity ?? available,
      priceUnit: price?.data['unit'] as String? ?? '',
      stockUnit: conversion != null ? price!.data['unit'] as String : 'ĐVT gốc',
      approximate: conversion?.approximate ?? false,
      stockAllowed: canReadStock, validUntil: until);
  }
}

/// Replaces the reader, including in-flight results, whenever the actual
/// account, permission, basket, customer, price list or warehouse changes.
class PosFactsScope extends StatefulWidget {
  final ErpIdentityClient client;
  final IdentitySession session;
  final String? branch, warehouse, customer, priceList, basket;
  final int revision;
  final Widget child;
  const PosFactsScope({super.key, required this.client, required this.session,
    required this.branch, required this.warehouse, required this.customer,
    required this.priceList, required this.basket, required this.revision, required this.child});
  static PosCatalogReader of(BuildContext context) =>
    context.dependOnInheritedWidgetOfExactType<_FactsInherited>()!.reader;
  @override State<PosFactsScope> createState() => _PosFactsScopeState();
}
class _PosFactsScopeState extends State<PosFactsScope> {
  late PosCatalogReader _reader;
  late String _stamp;
  String _identity() => jsonEncode([widget.session.actorId, widget.session.installationId,
    widget.session.token, widget.session.expiresAt.toIso8601String(), widget.branch,
    widget.warehouse, widget.customer, widget.priceList, widget.basket, widget.revision,
    widget.session.grants.map((g) => [g.roleId, g.permission, g.branchId, g.warehouseId]).toList()]);
  void _create() {
    _stamp = _identity();
    _reader = PosCatalogReader(client: widget.client, session: widget.session,
      branch: widget.branch, warehouse: widget.warehouse,
      customer: widget.customer, priceList: widget.priceList);
  }
  @override void initState() { super.initState(); _create(); }
  @override void didUpdateWidget(covariant PosFactsScope oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.client, widget.client) || _stamp != _identity()) {
      _reader.dispose(); _create();
    }
  }
  @override void dispose() { _reader.dispose(); super.dispose(); }
  @override Widget build(BuildContext context) => _FactsInherited(reader: _reader, child: widget.child);
}
class _FactsInherited extends InheritedWidget {
  final PosCatalogReader reader;
  const _FactsInherited({required this.reader, required super.child});
  @override bool updateShouldNotify(_FactsInherited oldWidget) => !identical(reader, oldWidget.reader);
}

class PosSkuFacts extends StatefulWidget {
  final String skuId, productId;
  const PosSkuFacts({super.key, required this.skuId, required this.productId});
  @override State<PosSkuFacts> createState() => _PosSkuFactsState();
}
class _PosSkuFactsState extends State<PosSkuFacts> {
  PosCatalogReader? _reader;
  PosCatalogSnapshot? _value;
  Timer? _expiry;
  int _request = 0;
  bool _expired = false;
  @override void didChangeDependencies() {
    super.didChangeDependencies();
    final reader = PosFactsScope.of(context);
    if (!identical(reader, _reader)) { _reader = reader; _load(); }
  }
  @override void didUpdateWidget(covariant PosSkuFacts oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.skuId != widget.skuId || oldWidget.productId != widget.productId) _load();
  }
  void _load() {
    _expiry?.cancel(); _value = null; _expired = false;
    final request = ++_request, reader = _reader;
    if (reader == null) return;
    unawaited(reader.load(widget.skuId, widget.productId).then((value) {
      if (!mounted || request != _request || !identical(reader, _reader)) return;
      final remaining = value.validUntil.difference(reader.now());
      setState(() { _value = value; _expired = remaining <= Duration.zero; });
      if (!_expired && (value.unitPrice != null || value.available != null)) {
        _expiry = Timer(remaining, () { if (mounted) setState(() => _expired = true); });
      }
    }));
  }
  @override void dispose() { ++_request; _expiry?.cancel(); super.dispose(); }
  @override Widget build(BuildContext context) {
    final value = _expired ? null : _value;
    final price = value?.unitPrice;
    final available = value?.available;
    final stockText = _expired ? 'Tồn cần làm mới' :
      _reader?.canReadStock != true ? 'Không có quyền xem tồn' :
      available == null ? 'Chưa xác minh tồn' :
      'Khả dụng: ${value!.approximate ? '≈ ' : ''}${erpNumberText(available)} ${value.stockUnit}';
    return Tooltip(message: 'Giá cho 1 đơn vị bán; số lượng khác được báo giá lại. '
      'Tồn khả dụng tại kho đang chọn chỉ là số liệu tham khảo, không giữ hàng. '
      'Bấm Làm mới để kiểm tra lại.', child: Column(
      crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min,
      children: [
        Text(price == null ? (_expired ? 'Giá cần làm mới' : 'Chưa xác minh giá') :
          '${erpVndText(price)} / ${value!.priceUnit}', key: ValueKey('pos-price-${widget.skuId}'),
          maxLines: 1, overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
        Text(stockText, key: ValueKey('pos-stock-${widget.skuId}'),
          maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11)),
      ]));
  }
}
