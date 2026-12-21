import 'dart:async';
import 'dart:math';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../local/local_store.dart';
import '../local/retail_cart_register.dart';
import 'erp_display.dart';
import 'app_update.dart';
import 'retail_receipt.dart';
import 'erp_number_input.dart';
import 'erp_tokens.dart';
import 'identity_client.dart';
import 'sales_workspace.dart' show erpRetailStepQuantity;
import 'pos_product_photo_cache.dart';
import 'pos_catalog_facts.dart';
import 'pos_keyboard_actions.dart';

/// POS is a separate task surface, not a cosmetic mode of the distribution
/// order editor. Only an acknowledged, atomic server POS checkout can
/// report issued inventory and settled payment; no client-side ledger writes.
class RetailPosWorkspace extends StatefulWidget {
  final ErpIdentityClient client;
  final IdentitySession session;
  final VoidCallback? onExit;
  final VoidCallback? onOpenTab;
  const RetailPosWorkspace({super.key,required this.client,required this.session,
    this.onExit,this.onOpenTab});
  @override State<RetailPosWorkspace> createState()=>_RetailPosWorkspaceState();
}

/// POS payment hint only. The server still owns the final checkout amount,
/// stock issue and payment receipts; no offline client confirmation is implied.
({BigInt? changeDue, BigInt? shortage, String? error}) erpPosPaymentPreview(
    String total, String cashReceived, String bankAmount) {
  final cashText=erpNumberCanonical(cashReceived);
  final bankText=erpNumberCanonical(bankAmount);
  final sale=BigInt.tryParse(total);
  final cash=BigInt.tryParse(cashText);
  final bank=BigInt.tryParse(bankText);
  if(sale==null||cash==null||bank==null||sale<BigInt.zero||
      cash<BigInt.zero||bank<BigInt.zero||
      cashText.length>16||bankText.length>16) {
    return (changeDue:null,shortage:null,error:'Nhập tiền nguyên VND hợp lệ.');
  }
  if(bank>sale) {
    return (changeDue:null,shortage:null,
      error:'Tiền chuyển khoản không được vượt tổng thanh toán.');
  }
  final requiredCash=sale-bank;
  final shortage=cash<requiredCash?requiredCash-cash:BigInt.zero;
  return (changeDue:shortage==BigInt.zero?cash-requiredCash:BigInt.zero,
    shortage:shortage,error:null);
}

class _RetailLine {
  final Map<String,dynamic> sku;
  String quantity;
  _RetailLine(this.sku,this.quantity);
  String get id=>sku['id']?.toString()??'';
}

class _RetailPosWorkspaceState extends State<RetailPosWorkspace> {
  final _search=TextEditingController();
  final _searchFocus=FocusNode();
  PosProductPhotoCache? _photoCache;
  void _clearPhotoCache(){_photoCache?.dispose();_photoCache=null;}
  Future<String?> _photoFor(Map<String,dynamic> sku){
    final branch=_branch,session=widget.session,client=widget.client;
    final productId=sku['productId'];
    if(branch==null||productId is! String||!session.grants.any((g)=>
      g.permission=='catalog.read'&&(g.branchId==null||g.branchId==branch)))return Future.value(null);
    final cache=_photoCache??=PosProductPhotoCache((id)=>client.productPhotos(session.token,branch,id));
    return cache.urlFor(productId);
  }
  Timer? _debounce,_quoteDebounce;
  Future<void> _scanTail=Future<void>.value();
  int _scanCount=0;
  bool _paymentDialogOpen=false;
  int _factsRevision=0;
  bool _refreshingFacts=false;
  bool get _canRefreshFacts=>_canConfigure&&_register!=null&&_hasSalesGrant&&
    !_preparingWalkIn&&!_refreshingFacts;
  Future<void> _refreshFacts()async{
    if(!_canRefreshFacts)return;
    final generation=_generation;
    setState((){_refreshingFacts=true;++_factsRevision;});
    try{
      await Future.wait([_quote(),_loadPosState(generation)]);
    }finally{
      if(mounted&&generation==_generation)setState(()=>_refreshingFacts=false);
    }
  }
  void _resetFastInput(){
    _debounce?.cancel();_quoteDebounce?.cancel();
    _scanTail=Future<void>.value();_scanCount=0;
    _paymentDialogOpen=false;_searching=false;_quoting=false;_refreshingFacts=false;
  }
  Future<void> _pendingWrite=Future<void>.value();
  RetailCartRegister? _register;
  bool _localBlocked=false;
  int _savingCount=0;
  String? _defaultPrice;
  String? get _activeBasket=>_register?.activeId;
  bool get _canSwitchBasket=>_canEditCart&&_scanCount==0&&!_preparingWalkIn;
  void _resetRegister(){
    _register=null;_localBlocked=false;_savingCount=0;
  }
  int _generation=0,_quoteVersion=0,_searchVersion=0,_catalogVersion=0,_customerChoiceVersion=0;
  bool _loading=true,_searching=false,_quoting=false,_configOpen=false,_cached=false,_catalogLoading=false;
  String? _branch,_warehouse,_priceList,_walkIn,_error,_quoteError,_total;
  List<Map<String,dynamic>> _branches=[],_warehouses=[],_priceLists=[],_customers=[],_matches=[],_catalog=[];
  List<_RetailLine> _lines=[];
  List<Map<String,dynamic>> _priced=[];
  Map<String,dynamic>? _shift,_pendingCheckout,_lastReceipt;
  bool _busyAction=false,_preparingWalkIn=false;
   String? _canonicalWalkIn;
  String? _posError;
  String _nonce()=>DateTime.now().microsecondsSinceEpoch.toString()+'-'+
    Random.secure().nextInt(0x7fffffff).toRadixString(16);
  bool get _canEditCart=>!_loading&&!_busyAction&&!_paymentDialogOpen&&!_refreshingFacts&&
    _register!=null&&!_localBlocked&&
    _pendingCheckout==null&&_branch!=null&&_warehouse!=null&&_hasSalesGrant;
  bool get _canConfigure=>!_loading&&!_busyAction&&!_paymentDialogOpen&&!_refreshingFacts&&
    !_localBlocked&&_savingCount==0&&
    _pendingCheckout==null&&_scanCount==0;
  bool get _canSettle=>!_loading&&_register!=null&&!_localBlocked&&_savingCount==0&&!_refreshingFacts&&
    !_preparingWalkIn&&_hasSalesGrant&&_scanCount==0&&_lines.isNotEmpty&&_total!=null&&_priceList!=null&&
    _walkIn!=null&&!_quoting&&_priced.length==_lines.length&&
    _shift!=null&&!_busyAction&&_pendingCheckout==null;


  @override void initState(){super.initState();unawaited(_loadBranches());}
  @override void didUpdateWidget(covariant RetailPosWorkspace old){
    super.didUpdateWidget(old);
    if(old.session.token!=widget.session.token||
        old.session.actorId!=widget.session.actorId||
        old.session.installationId!=widget.session.installationId||old.client!=widget.client){
      _clearPhotoCache();
      ++_generation;++_quoteVersion;++_searchVersion;++_catalogVersion;
      _resetFastInput();_resetRegister();_defaultPrice=null;_search.clear();
      _branch=null;_warehouse=null;_priceList=null;_walkIn=null;_canonicalWalkIn=null;_preparingWalkIn=false;++_customerChoiceVersion;
      _lines=[];_matches=[];_catalog=[];_priced=[];_total=null;_error=null;
      _shift=null;_pendingCheckout=null;_lastReceipt=null;_busyAction=false;
      unawaited(_loadBranches());
    }
  }
  @override void dispose(){
    ++_generation;++_quoteVersion;++_searchVersion;++_catalogVersion;
    _clearPhotoCache();
    _resetFastInput();_search.dispose();_searchFocus.dispose();
    super.dispose();
  }

  bool get _hasSalesGrant=>widget.session.grants.any((g)=>g.permission=='orders.create'&&
    (g.branchId==null||g.branchId==_branch));
  LocalScope? get _scope {
    if(_branch==null||_warehouse==null)return null;
    return widget.client.localScope(widget.session,_branch!,warehouse:_warehouse!);
  }
  Future<void> _loadBranches()async{
    final g=++_generation;
    if(mounted)setState((){_loading=true;_error=null;});
    try{
      final value=await widget.client.salesCatalog(widget.session,'branches');
      if(!mounted||g!=_generation)return;
      final allowed=value.items.where((b)=>b['active']!=false&&widget.session.grants.any((p)=>
        p.permission=='orders.create'&&(p.branchId==null||p.branchId==b['id']))).toList();
      setState((){_branches=allowed;_cached=value.cached;_loading=false;});
      if(allowed.isNotEmpty)await _loadBranch(allowed.first['id'] as String);
    }on ErpApiError catch(e){
      if(mounted&&g==_generation)setState((){_loading=false;_error=e.message;});
    }catch(_){
      if(mounted&&g==_generation)setState((){_loading=false;_error='Không tải được chi nhánh bán lẻ.';});
    }
  }
  Future<void> _loadBranch(String branch)async{
    _clearPhotoCache();
    final g=++_generation;
    ++_quoteVersion;++_searchVersion;++_catalogVersion;_resetFastInput();_resetRegister();_defaultPrice=null;
    setState((){
      _branch=branch;_warehouse=null;_priceList=null;_walkIn=null;_canonicalWalkIn=null;_preparingWalkIn=false;++_customerChoiceVersion;
      _lines=[];_priced=[];_matches=[];_catalog=[];_total=null;_quoteError=null;
      _loading=true;_error=null;_search.clear();
      _shift=null;_pendingCheckout=null;_lastReceipt=null;
    });
    try{
      final result=await Future.wait<Object>([
        widget.client.salesCatalog(widget.session,'warehouses',branchId:branch),
        widget.client.salesCatalog(widget.session,'price-lists',branchId:branch),
        widget.client.localSalesEntrySettings(widget.session,branch),
        widget.client.salesCatalog(widget.session,'customers',branchId:branch),
      ]);
      if(!mounted||g!=_generation)return;
      final warehouses=(result[0] as ({List<Map<String,dynamic>> items,bool cached})).items
        .where((w)=>w['active']!=false).toList();
      final lists=(result[1] as ({List<Map<String,dynamic>> items,bool cached})).items
        .where((p)=>p['active']!=false).toList();
      final settingsResult=result[2] as ({Map<String,dynamic> settings,bool cached});
      final settings=settingsResult.settings;
      final walkIn=settings['walkInCustomer'];
      final customers=(result[3] as ({List<Map<String,dynamic>> items,bool cached})).items
        .where((x)=>x['active']!=false).toList();
      if(walkIn is Map&&walkIn['id'] is String&&
         !customers.any((x)=>x['id']==walkIn['id'])){
        customers.insert(0,Map<String,dynamic>.from(walkIn));
      }
      final preferred=lists.where((p)=>p['code']?.toString().toUpperCase()=='RETAIL').firstOrNull;
      setState((){
        _warehouses=warehouses;_priceLists=lists;_customers=customers;
        _warehouse=warehouses.isEmpty?null:warehouses.first['id'] as String;
        _defaultPrice=(preferred??lists.firstOrNull)?['id'] as String?;
        _priceList=_defaultPrice;
        _cached=_cached||settingsResult.cached;
        _canonicalWalkIn=walkIn is Map&&walkIn['active']==true?walkIn['id'] as String?:null;
         _walkIn=_canonicalWalkIn;
      });
      await _pendingWrite;
      if(!mounted||g!=_generation)return;
      await _restoreCart(g);
      await _loadPosState(g);
      if(!mounted||g!=_generation)return;
      setState(()=>_loading=false);
      unawaited(_loadCatalog(g));
    }on ErpApiError catch(e){
      if(mounted&&g==_generation)setState((){_loading=false;_error=e.message;});
    }catch(_){
      if(mounted&&g==_generation)setState((){_loading=false;_error='Không tải được cấu hình quầy bán.';});
    }
  }
  void _applyRegister(RetailCartRegister register){
    final draft=register.active,restored=<_RetailLine>[];
    for(final item in (draft['lines'] as List)){
      final row=Map<String,dynamic>.from(item as Map);
      restored.add(_RetailLine(Map<String,dynamic>.from(row['sku'] as Map),row['quantity'] as String));
    }
    _quoteDebounce?.cancel();_debounce?.cancel();
    ++_quoteVersion;++_searchVersion;++_customerChoiceVersion;
    setState((){
      ++_factsRevision;
      _register=register;_localBlocked=false;_lines=restored;
      _walkIn=draft['customerId'] as String?;_priceList=draft['priceListId'] as String?;
      _pendingCheckout=register.pending;
      _priced=[];_total=null;_quoting=false;_quoteError=null;
      _matches=[];_searching=false;_search.clear();
    });
    if(_pendingCheckout==null)unawaited(_quote());
  }
  Future<void> _restoreCart(int generation)async{
    final scope=_scope,store=widget.client.localStore;
    if(scope==null)return;
    if(store==null){
      if(mounted&&generation==_generation)setState((){
        _localBlocked=true;_posError='Không có bộ nhớ giỏ an toàn trên thiết bị.';
      });
      return;
    }
    try{
      final register=await RetailCartRegister.open(store,scope,
        defaultCustomer:_canonicalWalkIn,defaultPrice:_defaultPrice);
      if(!mounted||generation!=_generation)return;
      _applyRegister(register);
    }catch(_){
      if(mounted&&generation==_generation)setState((){
        _localBlocked=true;_posError='Không khôi phục được giỏ. Tải lại trước khi bán.';
      });
    }
  }
  void _queueSave(){
    final register=_register,id=_activeBasket;
    if(register==null||id==null||_pendingCheckout!=null)return;
    final customer=_walkIn,price=_priceList;
    final lines=_lines.map((line)=><String,dynamic>{
      'sku':Map<String,dynamic>.from(line.sku),'quantity':line.quantity}).toList();
    setState(()=>_savingCount++);
    _pendingWrite=_pendingWrite.then((_)async{
      var saved=false;
      try{
        await register.saveActive(id,customer:customer,price:price,lines:lines);
        saved=true;
      }catch(_){}
      if(mounted&&identical(register,_register)){
        setState((){
          _savingCount--;
          _localBlocked=!saved;
          if(!saved)_posError='Chưa lưu được giỏ; dữ liệu trên màn hình vẫn giữ nguyên. Thử lưu lại hoặc tải giỏ đã lưu.';
          if(saved&&_savingCount==0&&_posError?.startsWith('Chưa lưu được giỏ')==true)_posError=null;
        });
      }
    });
  }
  Future<void> _switchBasket({String? id,bool add=false,bool discard=false})async{
    final register=_register,generation=_generation,originalId=_activeBasket;
    if(register==null||!_canSwitchBasket||id==register.activeId)return;
    if(discard&&_lines.isNotEmpty){
      final yes=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(
        title:const Text('Bỏ giỏ đang chọn?'),
        content:const Text('Chỉ xóa giỏ này, các giỏ khác vẫn được giữ.'),
        actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Giữ giỏ')),
          FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Bỏ giỏ'))]));
      if(yes!=true||!mounted||generation!=_generation||
          !identical(register,_register)||register.activeId!=originalId||!_canSwitchBasket)return;
    }
    setState(()=>_loading=true);
    try{
      await _pendingWrite;
      if(!mounted||generation!=_generation||!identical(register,_register))return;
      if(_localBlocked)return;
      if(add){
        await register.add(customer:_canonicalWalkIn,price:_defaultPrice);
      }else if(discard){
        await register.discard(customer:_canonicalWalkIn,price:_defaultPrice);
      }else if(id!=null){
        await register.select(id);
      }
      if(!mounted||generation!=_generation||!identical(register,_register))return;
      _applyRegister(register);
    }catch(_){
      if(mounted&&generation==_generation&&identical(register,_register))setState((){
        _localBlocked=true;_posError='Giỏ đã thay đổi ở cửa sổ khác hoặc chưa lưu được. Tải lại giỏ trước khi bán.';
      });
    }finally{
      if(mounted&&generation==_generation)setState(()=>_loading=false);
    }
  }
  Future<void> _reloadBaskets()async{
    if(_loading||_busyAction||_paymentDialogOpen||_savingCount!=0||_scanCount!=0||_preparingWalkIn)return;
    final generation=_generation;
    final yes=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(
      title:const Text('Tải lại giỏ đã lưu?'),
      content:const Text('Thay đổi chưa lưu trên màn hình có thể bị mất. Giỏ và giao dịch đã lưu không bị xóa.'),
      actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Quay lại')),
        FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Tải lại'))]));
    if(yes!=true||!mounted||generation!=_generation||_savingCount!=0||_busyAction||_scanCount!=0||_preparingWalkIn)return;
    setState((){_loading=true;_posError=null;});
    try{
      await _pendingWrite;
      if(!mounted||generation!=_generation)return;
      await _restoreCart(generation);
      if(mounted&&generation==_generation&&!_localBlocked)await _loadPosState(generation);
    }finally{
      if(mounted&&generation==_generation)setState(()=>_loading=false);
    }
  }
  Future<void> _setWarehouse(String value)async{
    if(value==_warehouse||!_canConfigure)return;
    final g=++_generation;
    ++_quoteVersion;++_searchVersion;++_catalogVersion;
    _resetFastInput();_resetRegister();
    setState((){
      _warehouse=value;_lines=[];_priced=[];_total=null;
      _walkIn=_canonicalWalkIn;_priceList=_defaultPrice;
      _loading=true;_search.clear();_shift=null;_lastReceipt=null;
      _pendingCheckout=null;++_customerChoiceVersion;
       // The pending server command remains retryable with the same key.
       // A warehouse switch must not leave the guest action disabled.
       _preparingWalkIn=false;
      _matches=[];_quoteError=null;
    });
    try{
      await _pendingWrite;
      if(!mounted||g!=_generation)return;
      await _restoreCart(g);
      await _loadPosState(g);
      if(!mounted||g!=_generation)return;
      setState(()=>_loading=false);
      unawaited(_loadCatalog(g));
    }catch(_){
      if(mounted&&g==_generation)setState((){
        _loading=false;_error='Không lưu được giỏ trước khi đổi kho.';
      });
    }
  }
  Future<void> _loadCatalog(int generation)async{
    final branch=_branch,request=++_catalogVersion;
    if(branch==null)return;
    if(mounted)setState(()=>_catalogLoading=true);
    try{
      // Bounded browsing is display data, not a verified price or stock fact.
      final result=await widget.client.salesCatalog(widget.session,'r1/skus',branchId:branch);
      if(!mounted||generation!=_generation||request!=_catalogVersion||branch!=_branch)return;
      setState((){
        _catalog=result.items.where((item)=>item['active']!=false).take(100).toList();
        _catalogLoading=false;
        _cached=_cached||result.cached;
      });
    }catch(_){
      if(mounted&&generation==_generation&&request==_catalogVersion)
        setState(()=>_catalogLoading=false);
    }
  }
  Future<void> _loadPosState(int g)async{
    if(_scope==null)return;
    try{
      final shift=await widget.client.posCurrentShift(widget.session.token,_branch!,_warehouse!);
      if(!mounted||g!=_generation)return;
      setState((){_shift=shift;if(!_localBlocked)_posError=null;});
    }on ErpApiError catch(e){
      if(mounted&&g==_generation)setState((){_shift=null;_posError=e.message;});
    }catch(_){
      if(mounted&&g==_generation)setState((){_shift=null;_posError='Chưa kết nối được ca bán.';});
    }
  }
  Future<void> _openShift()async{
    final branch=_branch,warehouse=_warehouse;
    if(branch==null||warehouse==null||_shift!=null||!_canConfigure)return;
    final generation=_generation,token=widget.session.token,actor=widget.session.actorId;
    bool current()=>mounted&&generation==_generation&&widget.session.token==token&&
      widget.session.actorId==actor&&_branch==branch&&_warehouse==warehouse;
    final counter=TextEditingController(text:'Quầy chính');
    final opening=TextEditingController(text:'0');
    final form=await showDialog<Map<String,String>>(context:context,builder:(ctx)=>AlertDialog(
      title:const Text('Mở ca bán hàng'),
      content:Column(mainAxisSize:MainAxisSize.min,children:[
        TextField(controller:counter,decoration:const InputDecoration(labelText:'Tên quầy')),
        TextField(controller:opening,keyboardType:TextInputType.number,
          inputFormatters:const [ErpGroupedNumberFormatter(maxIntegerDigits:16,maxFractionDigits:0)],
          decoration:const InputDecoration(labelText:'Tiền mặt đầu ca')),
      ]),
      actions:[
        TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Hủy')),
        FilledButton(onPressed:()=>Navigator.pop(ctx,{
          'counterName':counter.text.trim(),'openingCash':erpNumberCanonical(opening.text),
        }),child:const Text('Mở ca')),
      ]));
    counter.dispose();opening.dispose();
    if(form==null||!current()||!_canConfigure)return;
    if(form['counterName']==null||form['counterName']!.isEmpty||
       form['counterName']!.length>80||
       BigInt.tryParse(form['openingCash']??'')==null||
       BigInt.parse(form['openingCash']!)<BigInt.zero){
      setState(()=>_posError='Tên quầy hoặc tiền mặt đầu ca không hợp lệ.');
      return;
    }
    setState((){_busyAction=true;_posError=null;});
    try{
      // The original open request can have committed while another device was
      // refreshing this screen. Never create a second open-shift intent blindly.
      final existing=await widget.client.posCurrentShift(token,branch,warehouse);
      if(!current())return;
      if(existing!=null){
        setState(()=>_shift=existing);
        setState(()=>_posError='Đã có ca đang mở trên máy chủ. Kiểm tra ca trước khi thao tác.');
        return;
      }
      final intent={'branchId':branch,'warehouseId':warehouse,...form};
      final key='pos-shift-'+_nonce();
      try{
        await widget.client.posOpenShift(token,intent,key:key);
      }on ErpApiError catch(e){
        if(!current())return;
        // A conflict may mean another device opened this actor's shift.
        await _reconcileOpenShift(generation,branch,warehouse,token,form,e.message);
        return;
      }catch(_){
        if(!current())return;
        await _reconcileOpenShift(generation,branch,warehouse,token,form,
          'Không nhận được xác nhận mở ca.');
        return;
      }
      if(current())await _loadPosState(generation);
    }on ErpApiError catch(e){
      if(current())setState(()=>_posError=e.message+
        '; không gửi lệnh mở ca khi chưa kiểm tra được trạng thái.');
    }catch(_){
      if(current())setState(()=>_posError=
        'Không kết nối được trạng thái ca. Chưa gửi lệnh mở ca.');
    }finally{
      if(current())setState(()=>_busyAction=false);
    }
  }

  Future<void> _reconcileOpenShift(int generation,String branch,String warehouse,
      String token,Map<String,String> form,String reason)async{
    bool current()=>mounted&&generation==_generation&&widget.session.token==token&&
      _branch==branch&&_warehouse==warehouse;
    Map<String,dynamic>? server;
    try{server=await widget.client.posCurrentShift(token,branch,warehouse);}
    catch(_){
      if(current())setState(()=>_posError=
        '$reason Chưa đọc lại được ca trên máy chủ; không gửi lại tự động.');
      return;
    }
    if(!current())return;
    setState((){
      _shift=server;
      _posError=server==null
        ? '$reason Máy chủ chưa thấy ca đang mở; kiểm tra lại trước khi thử lần nữa.'
        : erpRetailShiftOpeningMatches(server,
            counterName:form['counterName'],openingCash:form['openingCash'])
          ? 'Máy chủ đã có ca khớp yêu cầu. Kiểm tra ca trước khi tiếp tục.'
          : 'Máy chủ có ca đang mở với thông tin khác. Không mở thêm ca.';
    });
  }
  Future<void> _closeShift()async{
    final shiftId=_shift?['id']?.toString(),branch=_branch,warehouse=_warehouse;
    if(shiftId==null||branch==null||warehouse==null||_busyAction||
       _pendingCheckout!=null||!_canConfigure)return;
    final generation=_generation,token=widget.session.token;
    bool current()=>mounted&&_generation==generation&&widget.session.token==token&&
      _branch==branch&&_warehouse==warehouse;
    setState((){_busyAction=true;_posError=null;});
    try{
      // Refetch server ledger-derived expected cash, never trust a cached shift.
      final fresh=await widget.client.posCurrentShift(token,branch,warehouse);
      if(!current())return;
      if(fresh==null||fresh['id']!=shiftId){
        await _loadPosState(generation);
        if(current())setState(()=>_posError='Ca bán đã thay đổi. Kiểm tra lại trước khi đóng.');
        return;
      }
      final expected=fresh['expectedCash'];
      if(expected is! String||BigInt.tryParse(expected)==null){
        setState(()=>_posError='Không xác minh được tiền mặt dự kiến từ máy chủ.');
        return;
      }
      final closing=TextEditingController(text:erpRetailShiftCountSuggestion(expected));
      final count=await showDialog<String>(context:context,builder:(ctx)=>AlertDialog(
        title:const Text('Đóng ca và đối soát tiền mặt'),
        content:Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.start,children:[
          Text('Tiền mặt dự kiến (đã tải lại): '+erpVndText(expected)),
          TextField(controller:closing,keyboardType:TextInputType.number,
            inputFormatters:const [ErpGroupedNumberFormatter(maxIntegerDigits:16,maxFractionDigits:0)],
            decoration:const InputDecoration(labelText:'Tiền mặt kiểm đếm')),
        ]),
        actions:[
          TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Hủy')),
          FilledButton(onPressed:()=>Navigator.pop(ctx,erpNumberCanonical(closing.text)),
            child:const Text('Xác nhận đóng ca')),
        ]));
      closing.dispose();
      if(count==null||!current())return;
      final physicalCash=BigInt.tryParse(count);
      if(physicalCash==null||physicalCash<BigInt.zero){
        setState(()=>_posError='Tiền mặt kiểm đếm phải là số nguyên không âm.');
        return;
      }
      // A lost ACK retries the same shift and same intent, never a new nonce.
      final result=await widget.client.posCloseShift(token,shiftId,{
        'branchId':branch,'warehouseId':warehouse,'closingCash':count,
      },key:erpRetailShiftCloseKey(shiftId));
      if(!current())return;
      await _loadPosState(generation);
      if(current())ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(
        'Đã đóng ca. Chênh lệch: '+erpVndText(result['variance']))));
    }on ErpApiError catch(e){
      if(current()){
        await _loadPosState(generation);
        if(current())setState(()=>_posError=e.message+
          '; hãy đối soát trạng thái ca trên máy chủ trước khi thử lại.');
      }
    }catch(_){
      if(current()){
        await _loadPosState(generation);
        if(current())setState(()=>_posError=
          'Chưa xác nhận được kết quả đóng ca. Đã tải lại trạng thái, không gửi lại tự động.');
      }
    }finally{if(current())setState(()=>_busyAction=false);}
  }
  Future<void> _checkoutDialog()async{
    if(!_canSettle||_paymentDialogOpen)return;
    final generation=_generation;
    setState(()=>_paymentDialogOpen=true);
    try{
      await _checkoutDialogBody(generation);
    }finally{
      if(mounted&&generation==_generation)setState(()=>_paymentDialogOpen=false);
    }
  }
  Future<void> _checkoutDialogBody(int generation)async{
    final total=_total,stamp=_cartStamp();
    if(!_canSettle||total==null||_branch==null||_warehouse==null||_shift==null)return;
    final cash=TextEditingController(text:erpNumberText(total));
    final bank=TextEditingController(text:'0');
    final route=DialogRoute<Map<String,String>>(context:context,
      builder:(ctx)=>StatefulBuilder(builder:(ctx,refresh){
        final preview=erpPosPaymentPreview(total,cash.text,bank.text);
        final valid=preview.error==null&&preview.shortage==BigInt.zero;
        return AlertDialog(
          title:const Text('Thanh toán tại quầy'),
          content:SingleChildScrollView(child:Column(
            mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.start,
            children:[
              Text('Khách cần thanh toán: '+erpVndText(total),
                style:const TextStyle(fontWeight:FontWeight.bold)),
              const SizedBox(height:12),
              TextField(key:const ValueKey('pos-cash-received'),controller:cash,
                keyboardType:TextInputType.number,
                inputFormatters:const [ErpGroupedNumberFormatter(maxIntegerDigits:16,maxFractionDigits:0)],
                onChanged:(_)=>refresh((){}),
                decoration:const InputDecoration(labelText:'Tiền mặt khách đưa')),
              const SizedBox(height:8),
              TextField(key:const ValueKey('pos-bank-amount'),controller:bank,
                keyboardType:TextInputType.number,
                inputFormatters:const [ErpGroupedNumberFormatter(maxIntegerDigits:16,maxFractionDigits:0)],
                onChanged:(_)=>refresh((){}),
                decoration:const InputDecoration(labelText:'Tiền chuyển khoản')),
              const SizedBox(height:8),
              Text(key:const ValueKey('pos-payment-preview'),
                preview.error??(preview.shortage!>BigInt.zero
                  ?'Còn thiếu: '+erpVndText(preview.shortage.toString())
                  :'Tiền thừa trả khách: '+erpVndText(preview.changeDue.toString())),
                style:TextStyle(fontWeight:FontWeight.w700,
                  color:valid?null:Theme.of(ctx).colorScheme.error)),
              const SizedBox(height:8),
              const Text('Chỉ xuất kho, ghi nhận thu tiền sau khi máy chủ xác nhận.'),
            ])),
          actions:[
            TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Quay lại')),
            FilledButton(key:const ValueKey('pos-confirm-payment'),
              onPressed:valid?()=>Navigator.pop(ctx,{
                'cashReceived':erpNumberCanonical(cash.text),
                'bankAmount':erpNumberCanonical(bank.text),
              }):null,child:const Text('Xác nhận thanh toán')),
          ]);
      }));
    final payment=await Navigator.of(context,rootNavigator:true).push(route);
    // A popped dialog remains in the overlay during its reverse animation.
    // Dispose controllers only after Flutter has detached all text fields.
    await route.completed;
    cash.dispose();bank.dispose();
    if(payment==null||!mounted||generation!=_generation||stamp!=_cartStamp()||!_canSettle)return;
    try{
      final totalMoney=BigInt.parse(total),cashMoney=BigInt.parse(payment['cashReceived']!),
        bankMoney=BigInt.parse(payment['bankAmount']!);
      if(cashMoney<BigInt.zero||bankMoney<BigInt.zero||bankMoney>totalMoney||
          cashMoney+bankMoney<totalMoney||payment.values.any((x)=>x.length>16)){
        setState(()=>_posError='Tiền mặt và chuyển khoản không đủ hoặc không hợp lệ.');
        return;
      }
    }catch(_){setState(()=>_posError='Nhập tiền nguyên VND hợp lệ.');return;}
    final fields=<String,dynamic>{
      'branchId':_branch,'warehouseId':_warehouse,'shiftId':_shift!['id'],
      'customerId':_walkIn,'priceListId':_priceList,...payment,
      'lines':_lines.asMap().entries.map((entry)=>({
        'sellSkuId':entry.value.id,'quantity':entry.value.quantity,
        'expectedPriceSignature':_priced[entry.key]['priceSignature'],
      })).toList(),
    };
    final register=_register;
    if(register==null){
      setState(()=>_posError='Không có kho lưu giao dịch an toàn trên thiết bị.');
      return;
    }
    final command={'key':'pos-checkout-'+_nonce(),'body':fields};
    try{
      await _pendingWrite;
      if(!mounted||generation!=_generation||stamp!=_cartStamp()||!_canSettle)return;
      await register.beginCheckout(command);
    }catch(_){if(mounted&&generation==_generation)setState((){
      _localBlocked=true;_posError='Giỏ chưa được khóa an toàn. Tải lại giỏ để kiểm tra giao dịch trước khi thanh toán.';
    });return;}
    if(!mounted||generation!=_generation||!identical(register,_register))return;
    setState(()=>_pendingCheckout=register.pending);
    await _resolvePendingCheckout();
  }
  Future<void> _resolvePendingCheckout()async{
    final pending=_pendingCheckout,scope=_scope,store=widget.client.localStore;
    if(pending==null||_busyAction||_localBlocked||scope==null||store==null)return;
    final key=pending['key']?.toString(),raw=pending['body'];
    if(key==null||raw is! Map)return;
    final fields=Map<String,dynamic>.from(raw);
    final branch=_branch,warehouse=_warehouse,token=widget.session.token;
    if(branch==null||warehouse==null||fields['branchId']!=branch||
        fields['warehouseId']!=warehouse)return;
    final generation=_generation,client=widget.client;
    bool current()=>mounted&&generation==_generation&&widget.session.token==token;
    setState((){_busyAction=true;_posError=null;});
    try{
      final prior=await client.posCheckoutRecovery(token,fields,key:key);
      if(!current())return;
      final receipt=prior??await client.posCheckout(token,fields,key:key);
      if(!current())return;
      await _applyPendingPosOutcome(receipt,key,branch,warehouse,token);
    }on ErpApiError catch(e){
      if(current())setState(()=>_posError=e.message+'; giữ giao dịch để đối soát, không thanh toán lần hai.');
    }catch(_){
      if(current())setState(()=>_posError='Chưa xác minh máy chủ đã nhận tiền. Hãy kiểm tra giao dịch, không tạo đơn khác.');
    }finally{if(current())setState(()=>_busyAction=false);}
  }

  /// Only a server-committed CANCELED receipt can unlock a rejected command.
  /// If checkout won the race, the same endpoint returns the PAID receipt.
  Future<void> _applyPendingPosOutcome(Map<String,dynamic> outcome,String key,
    String branch,String warehouse,String token)async{
    final register=_register,generation=_generation;
    if(register==null||!mounted||_branch!=branch||
       _warehouse!=warehouse||widget.session.token!=token)return;
    try{
      await register.finishCheckout(key,outcome,customer:_canonicalWalkIn,price:_defaultPrice);
    }catch(_){
      if(mounted&&generation==_generation&&identical(register,_register)){
        setState(()=>_localBlocked=true);
      }
      rethrow;
    }
    if(!mounted||generation!=_generation||!identical(register,_register)||
       widget.session.token!=token)return;
    _applyRegister(register);
    if(outcome['status']=='CANCELED'){
      setState(()=>_posError='Giao dịch cũ đã hủy an toàn. Có thể sửa giỏ và tính giá lại.');
      return;
    }
    setState((){_lastReceipt=outcome;_posError=null;});
    await _loadPosState(generation);
    if(mounted&&generation==_generation&&widget.session.token==token)await _showReceipt(outcome);
  }
  Future<void> _cancelPendingCheckout()async{
    final pending=_pendingCheckout;
    if(pending==null||_busyAction||_localBlocked)return;
    final key=pending['key']?.toString(),raw=pending['body'];
    final branch=_branch,warehouse=_warehouse,token=widget.session.token;
    if(key==null||raw is! Map||branch==null||warehouse==null)return;
    final fields=Map<String,dynamic>.from(raw);
    if(fields['branchId']!=branch||fields['warehouseId']!=warehouse)return;
    final generation=_generation,client=widget.client;
    bool current()=>mounted&&generation==_generation&&widget.session.token==token;
    setState((){_busyAction=true;_posError=null;});
    try{
      final outcome=await client.posCancelCheckout(token,fields,key:key);
      if(!current())return;
      await _applyPendingPosOutcome(outcome,key,branch,warehouse,token);
    }on ErpApiError catch(e){
      if(current())setState(()=>_posError=e.message+
        '; giao dịch vẫn được giữ cho đến khi máy chủ xác minh.');
    }catch(_){
      if(current())setState(()=>_posError='Chưa đối soát được lệnh hủy. '+
        'Không được tạo giao dịch khác trước khi kiểm tra lại.');
    }finally{if(current())setState(()=>_busyAction=false);}
  }
  Future<void> _printReceipt(Map<String,dynamic> receipt)async{
    final branch=_branch,warehouse=_warehouse,token=widget.session.token;
    final checkoutId=receipt['id'];
    if(!erpAndroidUpdateSupported||checkoutId is! String||
       branch==null||warehouse==null)return;
    try{
      final verified=await widget.client.posReceipt(token,branch,warehouse,checkoutId);
      if(!mounted||_branch!=branch||_warehouse!=warehouse||
          widget.session.token!=token)return;
      final html=erpRetailReceiptHtml(verified);
      final opened=await const MethodChannel('erp/pos_receipt').invokeMethod<bool>(
        'printReceipt',{'html':html});
      if(mounted&&opened!=true)throw const FormatException('Không mở được trình in');
    }catch(_){
      if(mounted)setState(()=>_posError='Không mở được trình in Android. Phiếu vẫn lưu trong lịch sử quầy.');
    }
  }
  Future<void> _showReceipt(Map<String,dynamic> receipt)async{
    if(!mounted)return;
    final label='Phiếu bán '+(receipt['documentNo']?.toString()??'');
    final action=await showDialog<String>(context:context,builder:(ctx)=>AlertDialog(
      title:Text(label),content:Column(mainAxisSize:MainAxisSize.min,
      crossAxisAlignment:CrossAxisAlignment.start,children:[
        const Text('Đã thanh toán và giao hàng tại quầy.'),
        Text('Tổng tiền: '+erpVndText(receipt['total'])),
        Text('Tiền mặt nhận: '+erpVndText(receipt['cashReceived'])),
        Text('Chuyển khoản: '+erpVndText(receipt['bankAmount'])),
        Text('Tiền trả lại: '+erpVndText(receipt['changeDue'])),
        if(receipt['returnStatus']=='PARTIAL'||receipt['returnStatus']=='RETURNED')
          Text('Tổng tiền đã hoàn: '+erpVndText(receipt['returnedAmount'])),
        if(receipt['partialReturns'] is List)
          ...(receipt['partialReturns'] as List).whereType<Map>().map((r)=>
            Text('Lần hoàn ${r['sequence']}: ${erpVndText(r['amount'])} '+
              (r['refundMethod']=='CASH'?'(tiền mặt)':'(chuyển khoản)'))),
      ]),
      actions:[
        if(receipt['returnId']==null&&receipt['returnStatus']!='PARTIAL'&&
            receipt['returnStatus']!='RETURNED'&&_shift!=null&&!_busyAction&&_canConfigure)
          TextButton.icon(
            key:const ValueKey('pos-return-from-receipt'),
            onPressed:()=>Navigator.pop(ctx,'return'),
            icon:const Icon(Icons.assignment_return_outlined),label:const Text('Hoàn toàn bộ')),
        if(receipt['lines'] is List&&receipt['returnId']==null&&
           receipt['returnStatus']!='RETURNED'&&_shift!=null&&!_busyAction&&_canConfigure)
          TextButton.icon(
            key:const ValueKey('pos-partial-return-from-receipt'),
            onPressed:()=>Navigator.pop(ctx,'partial'),
            icon:const Icon(Icons.assignment_return_outlined),label:const Text('Hoàn theo dòng')),
        if(erpAndroidUpdateSupported)TextButton.icon(
          onPressed:(){Navigator.pop(ctx);unawaited(_printReceipt(receipt));},
          icon:const Icon(Icons.print_outlined),label:const Text('In phiếu')),
        TextButton(onPressed:(){
          Clipboard.setData(ClipboardData(text:label+'\nTổng: '+
            erpVndText(receipt['total'])+'\nTiền thừa: '+erpVndText(receipt['changeDue'])));
          Navigator.pop(ctx);
        },child:const Text('Sao chép phiếu')),
        FilledButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Đóng')),
      ]));
    if(action=='return'&&mounted)await _returnSale(receipt);
    if(action=='partial'&&mounted)await _returnPartialSale(receipt);
  }
  Future<void> _showHistory()async{
    final branch=_branch,warehouse=_warehouse;
    if(branch==null||warehouse==null||_busyAction)return;
    setState(()=>_busyAction=true);
    try{
      final items=await widget.client.posCheckouts(widget.session.token,branch,warehouse);
      if(!mounted)return;
      await showModalBottomSheet<void>(context:context,isScrollControlled:true,
        builder:(ctx)=>SafeArea(child:FractionallySizedBox(heightFactor:.72,
          child:Column(children:[
            const Padding(padding:EdgeInsets.all(16),child:Text('Lịch sử bán tại quầy',
              style:TextStyle(fontSize:18,fontWeight:FontWeight.bold))),
            Expanded(child:items.isEmpty?const Center(child:Text('Chưa có giao dịch')):
              ListView.builder(itemCount:items.length,itemBuilder:(ctx,i){
                final item=items[i],returned=item['returned']==true;
                return ListTile(
                  leading:Icon(returned?Icons.assignment_return_outlined:Icons.receipt_long_outlined),
                  title:Text(item['documentNo']?.toString()??'Phiếu bán'),
                  subtitle:Text(returned?'Đã hoàn hàng':item['partiallyReturned']==true?
                     'Đã hoàn một phần':'Đã thanh toán'),
                  trailing:Text(erpVndText(item['total'])),
                  onTap:()async{
                    Navigator.pop(ctx);
                    try{
                      final receipt=await widget.client.posReceipt(widget.session.token,
                        branch,warehouse,item['id'] as String);
                      if(!mounted||branch!=_branch||warehouse!=_warehouse)return;
                      setState((){_lastReceipt=receipt;_busyAction=false;});
                      await _showReceipt(receipt);
                    }on ErpApiError catch(e){
                      if(mounted)setState(()=>_posError=e.message);
                    }
                  },
                );
              })),
          ]))));
    }on ErpApiError catch(e){if(mounted)setState(()=>_posError=e.message);}
    catch(_){if(mounted)setState(()=>_posError='Không tải được lịch sử quầy.');}
    finally{if(mounted)setState(()=>_busyAction=false);}
  }
  Future<void> _returnLastSale()async=>_returnSale(_lastReceipt);

  // T6-B: do not submit a new refund identity after a lost network ACK.
  // The original checkout ID remains the idempotency key across app restarts.
  Future<void> _returnSale(Map<String,dynamic>? receipt)async{
    final branch=_branch,warehouse=_warehouse,shift=_shift;
    if(receipt==null||receipt['returnId']!=null||
       receipt['returnStatus']=='PARTIAL'||receipt['returnStatus']=='RETURNED'||
       branch==null||warehouse==null||
       shift==null||_busyAction||!_canConfigure)return;
    final checkoutId=receipt['id'];
    String key;
    try{key=erpRetailReturnKey(checkoutId);}
    on FormatException{
      if(mounted)setState(()=>_posError='Phiếu bán không hợp lệ. Không thể hoàn hàng.');
      return;
    }
    final method=await showDialog<String>(context:context,builder:(ctx)=>AlertDialog(
      title:const Text('Hoàn trả toàn bộ giao dịch'),
      content:Text('Hoàn hàng về kho và hoàn '+erpVndText(receipt['total'])+
        '. Chọn cách thực trả tiền; mọi bút toán được ghi riêng.'),
      actions:[
        TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Hủy')),
        TextButton(onPressed:()=>Navigator.pop(ctx,'CASH'),child:const Text('Hoàn tiền mặt')),
        TextButton(onPressed:()=>Navigator.pop(ctx,'BANK_TRANSFER'),child:const Text('Hoàn chuyển khoản')),
      ]));
    if(method==null||!mounted||branch!=_branch||warehouse!=_warehouse||
       shift['id']!=_shift?['id']||!_canConfigure)return;
    final generation=_generation,token=widget.session.token;
    bool current()=>mounted&&generation==_generation&&widget.session.token==token&&
      branch==_branch&&warehouse==_warehouse;
    setState(()=>_busyAction=true);
    String? failure;
    try{
      await widget.client.posReturn(token,{
        'branchId':branch,'warehouseId':warehouse,'shiftId':shift['id'],
        'checkoutId':checkoutId,'refundMethod':method,
      },key:key);
    }on ErpApiError catch(e){failure=e.message;}
    catch(_){failure='Mất kết nối sau khi gửi hoàn hàng.';}
    // Read authoritative posted return, not a local timeout or guessed ACK.
    // A different cashier/refund method cannot masquerade as this receipt.
    Map<String,dynamic>? readback;
    try{
      readback=await widget.client.posReceipt(token,branch,warehouse,checkoutId as String);
    }catch(_){/* Keep the uncertain state visible; never report success. */}
    if(current()){
      final verified=erpRetailReturnReadbackMatches(readback,
        checkoutId:checkoutId,actorId:widget.session.actorId,shiftId:shift['id'],
        refundMethod:method,amount:receipt['total']);
      if(verified&&readback!=null){
        setState((){_lastReceipt=readback;++_factsRevision;_posError=null;});
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(
          'Đã đối soát hoàn hàng '+erpVndText(readback['returnAmount']))));
        try{await _loadPosState(generation);}
        catch(_){if(current())setState(()=>
          _posError='Hoàn hàng đã xác minh nhưng chưa tải lại được số liệu ca.');}
      }else{
        setState(()=>_posError=failure??
          'Chưa đối soát được hoàn tiền từ máy chủ. Mở lịch sử để kiểm tra trước khi thử lại.');
      }
    }
    if(current())setState(()=>_busyAction=false);
  }


  /// One posted partial return per server-observed sequence. Payment, stock
  /// and history are confirmed only by authoritative receipt readback.
  Future<void> _returnPartialSale(Map<String,dynamic> receipt)async{
    final branch=_branch,warehouse=_warehouse,shift=_shift,token=widget.session.token;
    final checkoutId=receipt['id'];
    if(branch==null||warehouse==null||shift==null||checkoutId is! String||
      !_canConfigure||_busyAction)return;
    final generation=_generation,shiftId=shift['id'],client=widget.client;
    bool current()=>mounted&&generation==_generation&&_branch==branch&&
      _warehouse==warehouse&&widget.session.token==token&&_shift?['id']==shiftId;
    setState((){_busyAction=true;_posError=null;});
    try{
      final fresh=await client.posReceipt(token,branch,warehouse,checkoutId);
      if(!current())return;
      if(fresh['returnId']!=null||fresh['returnStatus']=='RETURNED'){
        setState(()=>_posError='Phiếu này đã hoàn hết hàng.');
        return;
      }
      final count=fresh['returnCount'];
      if(count is! int||count<0||fresh['lines'] is! List){
        setState(()=>_posError='Chưa xác minh được lịch sử hoàn hàng.');
        return;
      }
      final available=(fresh['lines'] as List).whereType<Map>().where((line){
        try{return erpRetailReturnThousandths(line['remainingQuantity'])>BigInt.zero;}
        catch(_){return false;}
      }).map((line)=>Map<String,dynamic>.from(line)).toList();
      if(available.isEmpty){
        setState(()=>_posError='Không còn số lượng hàng được trả.');
        return;
      }
      var selected=0,invalid=false;
      final quantity=TextEditingController(
        text:available.first['remainingQuantity']?.toString()??'0');
      Map<String,dynamic>? choice;
      try{
        choice=await showDialog<Map<String,dynamic>>(context:context,
          builder:(ctx)=>StatefulBuilder(builder:(ctx,refresh){
            void submit(String method){
              final value=quantity.text.trim();
              try{
                final actual=erpRetailReturnThousandths(value);
                final remaining=erpRetailReturnThousandths(
                  available[selected]['remainingQuantity']);
                if(actual<=BigInt.zero||actual>remaining)
                  throw const FormatException('Số lượng không hợp lệ');
              }catch(_){refresh(()=>invalid=true);return;}
              Navigator.pop(ctx,{'method':method,'lineNo':available[selected]['lineNo'],
                'quantity':value});
            }
            return AlertDialog(
              title:const Text('Hoàn một phần phiếu bán'),
              content:SizedBox(width:400,child:Column(
                mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.start,
                children:[
                  const Text('Chọn mặt hàng và số lượng thực trả. Máy chủ tính tiền hoàn từ giá gốc và nhập trả kho.'),
                  const SizedBox(height:12),
                  DropdownButtonFormField<int>(
                    key:const ValueKey('pos-return-select-line'),
                    isExpanded:true,initialValue:selected,
                    decoration:const InputDecoration(labelText:'Mặt hàng trả',
                      border:OutlineInputBorder()),
                    items:List.generate(available.length,(i)=>DropdownMenuItem<int>(
                      value:i,child:Text(available[i]['productName']?.toString()??'Mặt hàng',
                        overflow:TextOverflow.ellipsis))),
                    onChanged:(i){if(i!=null)refresh((){
                      selected=i;invalid=false;
                      quantity.text=available[i]['remainingQuantity']?.toString()??'0';
                    });},
                  ),
                  const SizedBox(height:12),
                  TextField(
                    key:const ValueKey('pos-return-quantity'),
                    controller:quantity,
                    keyboardType:const TextInputType.numberWithOptions(decimal:true),
                    decoration:InputDecoration(
                      labelText:'Số lượng thực trả',
                      helperText:'Còn có thể trả: ${available[selected]['remainingQuantity']}',
                      border:const OutlineInputBorder()),
                    onChanged:(_){if(invalid)refresh(()=>invalid=false);},
                  ),
                  if(invalid)const Padding(padding:EdgeInsets.only(top:8),
                    child:Text('Nhập số lượng dương, không quá số lượng còn lại.',
                      style:TextStyle(color:Colors.red))),
                ])),
              actions:[
                TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Hủy')),
                TextButton(onPressed:()=>submit('BANK_TRANSFER'),
                  child:const Text('Hoàn chuyển khoản')),
                FilledButton(onPressed:()=>submit('CASH'),
                  child:const Text('Hoàn tiền mặt')),
              ],
            );
          }));
      }finally{quantity.dispose();}
      if(choice==null||!current())return;
      final chosenLines=<Map<String,dynamic>>[{
        'lineNo':choice['lineNo'],'quantity':choice['quantity'],
      }];
      final method=choice['method'];
      final key=erpRetailPartialReturnKey(checkoutId,count);
      String? failure;
      try{
        await client.posPartialReturn(token,{
          'branchId':branch,'warehouseId':warehouse,'shiftId':shiftId,
          'checkoutId':checkoutId,'refundMethod':method,
          'expectedReturnCount':count,'lines':chosenLines,
        },key:key);
      }on ErpApiError catch(e){failure=e.message;}
      catch(_){failure='Mất kết nối sau khi gửi hoàn hàng.';}
      Map<String,dynamic>? readback;
      try{readback=await client.posReceipt(token,branch,warehouse,checkoutId);}
      catch(_){/* Timeout is not a refund success. */}
      if(!current())return;
      final verified=erpRetailPartialReturnReadbackMatches(readback,
        checkoutId:checkoutId,actorId:widget.session.actorId,shiftId:shiftId,
        refundMethod:method,expectedReturnCount:count,lines:chosenLines);
      if(!verified||readback==null){
        setState(()=>_posError=failure??
          'Chưa đối soát được tiền hoàn. Mở lịch sử để kiểm tra, không hoàn lại khi chưa rõ.');
        return;
      }
      final posted=(readback['partialReturns'] as List).whereType<Map>().firstWhere(
        (r)=>r['sequence']==count+1);
      final refundAmount=posted['amount'];
      if(refundAmount is! String||BigInt.tryParse(refundAmount)==null){
        setState(()=>_posError='Chưa xác minh được số tiền hoàn từ máy chủ.');
        return;
      }
      setState((){_lastReceipt=readback;_posError=null;++_factsRevision;});
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content:Text('Hoàn ${erpVndText(refundAmount)} '+
          (method=='CASH'?'tiền mặt':'chuyển khoản')+
          ' đã được máy chủ xác nhận.')));
      try{await _loadPosState(generation);}
      catch(_){if(current())setState(()=>
        _posError='Hoàn hàng đã xác minh nhưng chưa tải lại được số liệu ca.');}
    }on ErpApiError catch(e){
      if(current())setState(()=>_posError=e.message);
    }catch(_){
      if(current())setState(()=>_posError='Chưa tải được phiếu để hoàn từng phần.');
    }finally{if(current())setState(()=>_busyAction=false);}
  }

  Future<void> _chooseWalkIn()async{
     final branch=_branch,actor=widget.session.actorId;
     if(branch==null||!_canConfigure||!_hasSalesGrant||_preparingWalkIn)return;
     if(_canonicalWalkIn!=null){
       setState((){++_customerChoiceVersion;_walkIn=_canonicalWalkIn;});
       _queueSave();unawaited(_quote());
       return;
     }
     final generation=_generation,choiceVersion=_customerChoiceVersion;
     const kind='sales.walk-in.prepare';
     final pending=widget.client.pendingR1(actor,branch,kind);
     final key=pending?.key??'pos-walk-in-'+_nonce();
     if(pending==null){
       widget.client.retainR1(actor,branch,kind,{'branchId':branch},key);
     }
     setState((){_preparingWalkIn=true;_posError=null;});
     try{
       final customer=await widget.client.prepareSalesWalkIn(widget.session.token,branch,key:key);
       if(!mounted||generation!=_generation||_branch!=branch||
          widget.session.actorId!=actor)return;
       final customerId=customer['id'];
       if(customerId is! String||customerId.isEmpty)throw const FormatException('WALK_IN_ID');
       widget.client.clearR1(actor,branch,kind);
       setState((){
         _canonicalWalkIn=customerId;
         if(!_customers.any((x)=>x['id']==customerId))_customers.insert(0,customer);
         // A later explicit customer choice always wins over the HTTP response.
         if(choiceVersion==_customerChoiceVersion)_walkIn=customerId;
       });
       if(choiceVersion==_customerChoiceVersion){_queueSave();unawaited(_quote());}
     }on ErpApiError catch(e){
       if(e.status==400||e.status==404||e.status==409)
         widget.client.clearR1(actor,branch,kind);
       if(mounted&&generation==_generation)setState(()=>_posError=e.message);
     }catch(_){
       if(mounted&&generation==_generation)setState(()=>
         _posError='Chưa xác minh được khách lẻ. Bấm lại để kiểm tra cùng yêu cầu.');
     }finally{
       if(mounted&&generation==_generation)setState(()=>_preparingWalkIn=false);
     }
   }
   void _changePriceList(String value){
    if(value==_priceList||!_canConfigure)return;
    setState((){_priceList=value;});
    _queueSave();unawaited(_quote());
  }
  String _cartStamp()=>[
    _branch,_warehouse,_activeBasket,_priceList,_walkIn,
    ..._lines.map((x)=>x.id+':'+x.quantity),
  ].join('|');

  // Invalidate immediately, then coalesce rapid quantity edits. Old signatures
  // are never eligible for checkout while a new quote is pending.
  void _scheduleQuote(){
    _quoteDebounce?.cancel();
    ++_quoteVersion;
    setState((){_priced=[];_total=null;_quoteError=null;_quoting=_lines.isNotEmpty;});
    if(_lines.isEmpty)return;
    _quoteDebounce=Timer(const Duration(milliseconds:120),()=>unawaited(_quote()));
  }
  Future<void> _quote()async{
    _quoteDebounce?.cancel();
    final version=++_quoteVersion,stamp=_cartStamp();
    setState((){_priced=[];_total=null;_quoteError=null;_quoting=_lines.isNotEmpty;});
    if(_lines.isEmpty)return;
    if(_branch==null||_warehouse==null||_walkIn==null||_priceList==null){
      setState((){_quoting=false;_quoteError='Chưa có khách lẻ, kho hoặc bảng giá được cấu hình.';});
      return;
    }
    try{
      final result=await widget.client.salesPricePreview(widget.session.token,{
        'branchId':_branch,'customerId':_walkIn,'priceListId':_priceList,
        'lines':_lines.map((line)=>{'sellSkuId':line.id,'quantity':line.quantity}).toList(),
      });
      if(!mounted||version!=_quoteVersion||stamp!=_cartStamp())return;
      final quoted=(result['lines'] as List).map((x)=>Map<String,dynamic>.from(x as Map)).toList();
      if(quoted.length!=_lines.length)throw const FormatException('Lệch số dòng giá');
      if(quoted.any((row)=>row['priceSignature'] is! String||
         row['unitPrice'] is! String||row['lineTotal'] is! String)){
        throw const FormatException('Giá chưa được xác nhận');
      }
      setState((){_priced=quoted;_total=result['grandTotal']?.toString();_quoting=false;});
    }on ErpApiError catch(e){
      if(mounted&&version==_quoteVersion)setState((){_quoting=false;_quoteError=e.message;});
    }catch(_){
      if(mounted&&version==_quoteVersion)setState((){
        _quoting=false;_quoteError='Chưa xác minh được giá từ máy chủ.';
      });
    }
  }
  void _editCart(Map<String,dynamic> sku,{int delta=1,bool refocus=true}){
    if(!_canEditCart||sku['id'] is! String)return;
    final id=sku['id'] as String;
    final at=_lines.indexWhere((x)=>x.id==id);
    if(at<0&&(_lines.length>=30||delta<0)){
      if(delta>0)setState(()=>_posError='Giỏ đã đủ 30 mặt hàng.');
      return;
    }
    if(at<0){setState(()=>_lines.add(_RetailLine(sku,'1')));}
    else{
      final next=erpRetailStepQuantity(_lines[at].quantity,delta);
      if(next==null){setState(()=>_posError='Số lượng vượt giới hạn hợp lệ.');return;}
      setState(()=>_lines[at].quantity=next);
    }
    _queueSave();_scheduleQuote();
    if(refocus){_search.clear();_onSearch('');_searchFocus.requestFocus();}
  }
  void _remove(int i){
    if(!_canEditCart||i<0||i>=_lines.length)return;
    setState(()=>_lines.removeAt(i));
    _queueSave();_scheduleQuote();
  }
  void _onSearch(String query){
    _debounce?.cancel();
    final term=query.trim();
    ++_searchVersion;
    setState((){_matches=[];_searching=term.isNotEmpty;});
    if(term.isEmpty)return;
    _debounce=Timer(const Duration(milliseconds:230),()=>unawaited(_findSku(term)));
  }
  Future<List<Map<String,dynamic>>> _findSku(String term)async{
    final branch=_branch,request=++_searchVersion;
    if(branch==null||term.trim().isEmpty)return [];
    setState(()=>_searching=true);
    try{
      final result=await widget.client.salesCatalog(widget.session,'r1/skus',
        branchId:branch,query:term);
      if(!mounted||request!=_searchVersion||_branch!=branch)return [];
      final rows=result.items.where((x)=>x['active']!=false).toList();
      setState((){_matches=rows;_searching=false;_cached=result.cached;});
      return rows;
    }catch(_){
      if(mounted&&request==_searchVersion)setState((){
        _searching=false;_matches=[];_error='Không tìm được SKU. Kiểm tra kết nối và thử lại.';
      });
      return [];
    }
  }
  Future<void> _onScan(String text)async{
    final term=text.trim(),branch=_branch,generation=_generation;
    if(term.isEmpty||branch==null||!_canEditCart)return;
    final client=widget.client,session=widget.session;
    // Clear the submitted buffer now, not when a slow response returns.
    _debounce?.cancel();_search.clear();_onSearch('');_searchFocus.requestFocus();
    final displayVersion=_searchVersion;
    setState(()=>_scanCount++);
    // Accepted Enter events are independent of search-as-you-type and are
    // processed in order. Retired scope results cannot mutate the new cart.
    final next=_scanTail.then((_)async{
      try{
        if(!mounted||generation!=_generation||!_canEditCart)return;
        final result=await client.salesCatalog(session,'r1/skus',branchId:branch,query:term);
        if(!mounted||generation!=_generation||!_canEditCart)return;
        final rows=result.items.where((sku)=>sku['active']!=false).toList();
        final exact=rows.where((sku)=>sku['barcode']?.toString()==term||
          sku['code']?.toString().toLowerCase()==term.toLowerCase()).toList();
        if(result.cached)setState(()=>_cached=true);
        if(exact.length==1){
          _editCart(exact.single,refocus:false);
        }else if(displayVersion==_searchVersion&&_search.text.isEmpty){
          setState((){
            _search.text=term;_matches=rows;
            _posError=exact.length>1?'Có nhiều SKU trùng mã, hãy chọn đúng sản phẩm.':
              rows.isEmpty?'Không tìm thấy mã đã quét.':null;
          });
        }else{
          setState(()=>_posError='Có mã quét không xác định duy nhất: '+term);
        }
      }catch(_){
        if(mounted&&generation==_generation)setState(()=>_posError=
          'Chưa tìm được mã '+term+'. Kiểm tra kết nối và quét lại.');
      }finally{
        if(mounted&&generation==_generation)setState(()=>_scanCount--);
      }
    });
    _scanTail=next;
    await next;
  }


  // Desktop: a real two-region register. Search/catalog stays visible while
  // the right basket preserves quoted totals and a fixed payment footer.
  Widget _catalogPanel(ErpPalette palette,bool wide,bool keyboardOpen){
    final typing=_search.text.trim().isNotEmpty;
    final rows=typing?_matches:(wide?_catalog:<Map<String,dynamic>>[]);
    return Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
        TextField(key:const ValueKey('pos-sku-search'),controller:_search,focusNode:_searchFocus,
          enabled:_canEditCart,
          textInputAction:TextInputAction.search,autocorrect:false,
          onChanged:_onSearch,onSubmitted:(value)=>unawaited(_onScan(value)),
          decoration:InputDecoration(
            prefixIcon:const Icon(Icons.qr_code_scanner),hintText:'Quét mã vạch hoặc tìm sản phẩm',
            isDense:true,border:const OutlineInputBorder(),
            suffixIcon:(_searching||_scanCount>0)?const Padding(padding:EdgeInsets.all(12),
              child:SizedBox(height:16,width:16,child:CircularProgressIndicator(strokeWidth:2))):
              _search.text.isNotEmpty?IconButton(tooltip:'Xóa tìm kiếm',
                onPressed:(){_search.clear();_onSearch('');setState((){});},
                icon:const Icon(Icons.close)):null)),

      if(wide)Padding(padding:const EdgeInsets.symmetric(vertical:10),
        child:Text(typing?'Kết quả tìm kiếm':'Danh mục sản phẩm',
          style:TextStyle(fontWeight:FontWeight.w700,color:palette.ink))),
      if(wide)Expanded(child:rows.isEmpty
        ?Center(child:Text(_catalogLoading&&!typing||_searching
          ?'Đang tìm sản phẩm…':typing?'Không tìm thấy sản phẩm':'Chưa có sản phẩm trong danh mục',
          style:TextStyle(color:palette.muted)))
        :LayoutBuilder(builder:(context,size)=>GridView.builder(
          key:const ValueKey('pos-products-grid'),
          gridDelegate:const SliverGridDelegateWithMaxCrossAxisExtent(
            maxCrossAxisExtent:224,mainAxisExtent:288,crossAxisSpacing:10,mainAxisSpacing:10),
          itemCount:rows.length,
          itemBuilder:(context,i){
            final item=rows[i];

            return Material(color:palette.surface,clipBehavior:Clip.antiAlias,
              shape:RoundedRectangleBorder(borderRadius:BorderRadius.circular(9),
                side:BorderSide(color:palette.border)),
              child:InkWell(
                key:ValueKey('pos-grid-item-'+item['id'].toString()),
                onTap:_canEditCart?()=>_editCart(item):null,
                child:Padding(padding:const EdgeInsets.all(8),child:Column(
                  crossAxisAlignment:CrossAxisAlignment.start,children:[
                    // Wide-screen catalog: photos take the main visual space
                    // instead of a 44x44 avatar inside an oversized card.
                    Expanded(child:SizedBox(
                      key:ValueKey('pos-product-image-'+item['id'].toString()),
                      width:double.infinity,
                      child:ClipRRect(borderRadius:BorderRadius.circular(7),
                        child:ColoredBox(color:palette.mint,
                          child:FutureBuilder<String?>(
                            future:_photoFor(item),
                            key:ValueKey('pos-photo-${_generation}-${item['id']}'),
                            builder:(context,snapshot){
                              final url=snapshot.data;
                              final placeholder=Center(child:Icon(
                                Icons.inventory_2_outlined,size:42,color:palette.muted));
                              if(snapshot.connectionState!=ConnectionState.done||url==null){
                                return placeholder;
                              }
                              return Image.network(url,fit:BoxFit.contain,
                                width:double.infinity,height:double.infinity,
                                errorBuilder:(_,__,___)=>placeholder);
                            }))))),
                    const SizedBox(height:7),
                    Text(item['productName']?.toString()??item['name']?.toString()??'Sản phẩm',
                      maxLines:2,overflow:TextOverflow.ellipsis,
                      style:TextStyle(fontWeight:FontWeight.w700,color:palette.ink,
                        fontSize:13,height:1.15)),
                    const SizedBox(height:4),
                    Text([item['code'],item['unitCode']]
                      .where((v)=>v!=null&&v.toString().isNotEmpty).join(' · '),
                      maxLines:1,overflow:TextOverflow.ellipsis,
                      style:TextStyle(color:palette.muted,fontSize:11)),
                    const SizedBox(height:6),
                    Row(children:[
                      Expanded(child:PosSkuFacts(
                        skuId:item['id']?.toString()??'',productId:item['productId']?.toString()??'')),
                      Icon(Icons.add_circle,color:palette.primary,size:23),
                    ]),
                  ]))),
              );
          }))),
      if(!wide&&rows.isNotEmpty)ConstrainedBox(
        constraints:BoxConstraints(maxHeight:keyboardOpen?140:190),
        child:ListView.builder(key:const ValueKey('pos-search-results'),shrinkWrap:true,
          itemCount:rows.length,itemBuilder:(context,i){
            final item=rows[i];
            return ListTile(key:ValueKey('pos-result-'+item['id'].toString()),
              dense:true,visualDensity:VisualDensity.compact,isThreeLine:true,
              leading:const Icon(Icons.add_circle_outline),
              title:Text(item['productName']?.toString()??item['name']?.toString()??'Sản phẩm',
                maxLines:1,overflow:TextOverflow.ellipsis),
              subtitle:Column(crossAxisAlignment:CrossAxisAlignment.start,mainAxisSize:MainAxisSize.min,children:[
                Text([item['code'],item['unitCode'],item['barcode']]
                  .where((v)=>v!=null&&v.toString().isNotEmpty).join(' · '),
                  maxLines:1,overflow:TextOverflow.ellipsis),
                PosSkuFacts(skuId:item['id']?.toString()??'',productId:item['productId']?.toString()??''),
              ]),
              onTap:_canEditCart?()=>_editCart(item):null);
          })),
        if(_loading)const LinearProgressIndicator(),
        if(_error!=null)Text(_error!,style:TextStyle(color:palette.danger)),
        if(_cached)Text('Dữ liệu danh mục lưu trên máy. Giá cần xác minh trực tuyến.',
          style:TextStyle(color:palette.warning,fontSize:12)),
        const SizedBox(height:8),

    ]);
  }

  Widget _basketTabs(ErpPalette palette){
    final register=_register;
    if(register==null)return const SizedBox.shrink();
    final rows=register.baskets;
    return Row(children:[
      Expanded(child:SingleChildScrollView(scrollDirection:Axis.horizontal,
        child:Row(children:rows.map((basket){
          final id=basket['id'] as String,number=basket['number'];
          final selected=id==register.activeId;
          final count=selected?_lines.length:(basket['lines'] as List).length;
          return Padding(padding:const EdgeInsets.only(right:4),child:ChoiceChip(
            key:ValueKey('pos-basket-$id'),selected:selected,
            showCheckmark:false,
            padding:const EdgeInsets.symmetric(horizontal:4),
            labelPadding:const EdgeInsets.symmetric(horizontal:6),
            label:Text('Giỏ $number · $count'),
            onSelected:_canSwitchBasket?(value){
              if(value&&!selected)unawaited(_switchBasket(id:id));
            }:null));
        }).toList()))),
      IconButton(key:const ValueKey('pos-basket-new'),tooltip:'Giỏ mới (F4)',
        onPressed:_canSwitchBasket&&rows.length<RetailCartRegister.maxBaskets
          ?()=>unawaited(_switchBasket(add:true)):null,
        icon:const Icon(Icons.add_circle_outline)),
      IconButton(key:const ValueKey('pos-basket-discard'),tooltip:'Bỏ giỏ đang chọn',
        onPressed:_canSwitchBasket?()=>unawaited(_switchBasket(discard:true)):null,
        icon:Icon(Icons.close,color:palette.muted)),
    ]);
  }
  Widget _basketPanel(ErpPalette palette,bool keyboardOpen)=>Column(
    crossAxisAlignment:CrossAxisAlignment.stretch,children:[
        if(!keyboardOpen)_basketTabs(palette),
        Row(children:[
          Expanded(child:Text('Giỏ hàng · '+_lines.length.toString()+' mặt hàng',
            style:TextStyle(fontWeight:FontWeight.w700,color:palette.ink))),
          if(_lines.isNotEmpty)TextButton(
            key:const ValueKey('pos-clear-cart'),onPressed:_canEditCart&&_scanCount==0?(){
              setState(()=>_lines=[]);_queueSave();_scheduleQuote();
            }:null,child:const Text('Xóa giỏ')),
        ]),
        Expanded(child:_lines.isEmpty
          ?Center(child:Text('Quét mã hoặc chọn sản phẩm để bắt đầu',
            style:TextStyle(color:palette.muted)))
          :ListView.separated(key:const ValueKey('pos-cart'),itemCount:_lines.length,
            separatorBuilder:(_,__)=>Divider(color:palette.border,height:1),
            itemBuilder:(context,i){
              final line=_lines[i],quoted=i<_priced.length?_priced[i]:null;
              return Padding(padding:const EdgeInsets.symmetric(vertical:7),
                child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
                  Row(children:[
                    Expanded(child:Text(line.sku['productName']?.toString()??
                      line.sku['code']?.toString()??'Sản phẩm',
                      maxLines:2,overflow:TextOverflow.ellipsis,
                      style:TextStyle(color:palette.ink,fontWeight:FontWeight.w700))),
                    const SizedBox(width:6),
                    Text(erpVndText(quoted?['lineTotal']),
                      style:TextStyle(color:palette.ink,fontWeight:FontWeight.w800)),
                  ]),
                  const SizedBox(height:3),
                  Row(children:[
                    Expanded(child:Text([line.sku['code'],line.sku['unitCode']]
                      .where((v)=>v!=null&&v.toString().isNotEmpty).join(' · '),
                      maxLines:1,overflow:TextOverflow.ellipsis,
                      style:TextStyle(color:palette.muted,fontSize:11))),
                    const SizedBox(width:6),
                    Text(quoted==null?'Chưa xác minh giá':
                      erpVndText(quoted['unitPrice'])+' / '+(line.sku['unitCode']?.toString()??''),
                      style:TextStyle(color:palette.muted,fontSize:11)),
                  ]),
                  const SizedBox(height:3),
                  Row(children:[
                    IconButton(key:ValueKey('pos-minus-'+i.toString()),
                      constraints:const BoxConstraints(minWidth:40,minHeight:40),
                      padding:EdgeInsets.zero,iconSize:21,
                      onPressed:!_canEditCart||line.quantity=='1'?null:()=>_editCart(line.sku,delta:-1,refocus:false),
                      tooltip:'Giảm số lượng',icon:const Icon(Icons.remove_circle_outline)),
                    Padding(padding:const EdgeInsets.symmetric(horizontal:3),
                      child:Text(erpNumberText(line.quantity),
                        style:TextStyle(color:palette.ink,fontWeight:FontWeight.w800))),
                    IconButton(key:ValueKey('pos-plus-'+i.toString()),
                      constraints:const BoxConstraints(minWidth:40,minHeight:40),
                      padding:EdgeInsets.zero,iconSize:21,
                      onPressed:_canEditCart?()=>_editCart(line.sku,refocus:false):null,
                      tooltip:'Tăng số lượng',icon:const Icon(Icons.add_circle_outline)),
                    const Spacer(),
                    IconButton(key:ValueKey('pos-remove-'+i.toString()),
                      constraints:const BoxConstraints(minWidth:40,minHeight:40),
                      padding:EdgeInsets.zero,iconSize:21,
                      onPressed:_canEditCart?()=>_remove(i):null,
                      tooltip:'Bỏ sản phẩm',icon:const Icon(Icons.delete_outline)),
                  ]),
                ]));
            })),

        if(_quoting)const LinearProgressIndicator(),
        if(_quoteError!=null)Text(_quoteError!,style:TextStyle(color:palette.danger,fontSize:12)),
        if(!keyboardOpen)Divider(color:palette.border),
        if(!keyboardOpen)Row(children:[
          Text('Tạm tính',style:TextStyle(fontWeight:FontWeight.w700,color:palette.ink)),
          const SizedBox(width:8),
          Expanded(child:Text(erpVndText(_total),key:const ValueKey('pos-grand-total'),
            textAlign:TextAlign.end,maxLines:1,overflow:TextOverflow.ellipsis,
            style:TextStyle(fontSize:20,fontWeight:FontWeight.w800,color:palette.primary))),
        ]),
        if(keyboardOpen)Align(alignment:Alignment.centerRight,
          child:Text('Tạm tính: '+erpVndText(_total),
            style:TextStyle(fontWeight:FontWeight.w700,color:palette.primary))),
        if(!keyboardOpen)const SizedBox(height:6),
        if(_busyAction)const LinearProgressIndicator(),
        if(!keyboardOpen&&_pendingCheckout!=null)FilledButton.icon(
          key:const ValueKey('pos-reconcile'),
          onPressed:_busyAction||_localBlocked?null:_resolvePendingCheckout,
          icon:const Icon(Icons.sync),
          label:const Text('Kiểm tra giao dịch chưa có xác nhận')),
        if(!keyboardOpen&&_pendingCheckout!=null)OutlinedButton.icon(
          key:const ValueKey('pos-cancel-intent'),
          onPressed:_busyAction||_localBlocked?null:_cancelPendingCheckout,
          icon:const Icon(Icons.cancel_outlined),
          label:const Text('Hủy lệnh sau đối soát để sửa giỏ')),
        if(!keyboardOpen&&_pendingCheckout==null)FilledButton.icon(key:const ValueKey('pos-checkout-disabled'),
          onPressed:_canSettle&&!_paymentDialogOpen?_checkoutDialog:null,icon:const Icon(Icons.point_of_sale),
          label:Text(_shift==null?'Mở ca trước khi thanh toán':
            _canSettle?'Thanh toán và hoàn tất bán':'Chọn hàng và xác minh giá để thanh toán')),
        if(!keyboardOpen)const SizedBox(height:3),
        if(!keyboardOpen)Text(_pendingCheckout!=null
          ?'Không tạo giao dịch mới khi chưa đối soát kết quả máy chủ.'
          :'Chỉ xác nhận đã bán khi máy chủ ghi nhận đủ xuất kho và thanh toán.',
          key:const ValueKey('pos-no-fake-settlement'),
          textAlign:TextAlign.center,style:TextStyle(fontSize:11,color:palette.muted)),

    ]);

  @override Widget build(BuildContext context){
    final palette=ErpPalette.of(context);
    return LayoutBuilder(builder:(context,bounds){
      final wide=bounds.maxWidth>=700&&!erpAndroidUpdateSupported;
      final keyboardOpen=MediaQuery.viewInsetsOf(context).bottom>0;
      final status=_branch==null?'Chọn chi nhánh':
        _warehouses.where((x)=>x['id']==_warehouse).firstOrNull?['name']?.toString()??'Chọn kho';
      return PosFactsScope(client:widget.client,session:widget.session,
        branch:_branch,warehouse:_warehouse,customer:_walkIn,priceList:_priceList,
        basket:_activeBasket,revision:_factsRevision,
        child:PosKeyboardActions(
          onSearch:_canEditCart?(){if(_canEditCart)_searchFocus.requestFocus();}:null,
          onNewBasket:_canSwitchBasket&&(_register?.baskets.length??0)<RetailCartRegister.maxBaskets
            ?()=>unawaited(_switchBasket(add:true)):null,
          onRefresh:_canRefreshFacts?()=>unawaited(_refreshFacts()):null,
          onCheckout:!keyboardOpen&&_canSettle&&!_paymentDialogOpen
            ?()=>unawaited(_checkoutDialog()):null,
          child:SafeArea(top:true,child:Padding(
        key:const ValueKey('erp-pos-workspace'),
        padding:EdgeInsets.symmetric(horizontal:wide?16:12,vertical:wide?12:8),
        child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
        Row(children:[
          if(widget.onExit!=null)IconButton(
            key:const ValueKey('pos-fullscreen-back'),tooltip:'Về ERP',
            onPressed:_localBlocked||_savingCount>0||_busyAction||_paymentDialogOpen?null:widget.onExit,icon:const Icon(Icons.arrow_back)),
          Icon(Icons.point_of_sale,color:palette.primary,size:24),
          const SizedBox(width:8),
          Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
            Text('Bán tại quầy',style:TextStyle(fontSize:19,fontWeight:FontWeight.w800,color:palette.ink)),
            Text(status,maxLines:1,overflow:TextOverflow.ellipsis,
              style:TextStyle(color:palette.muted,fontSize:12)),
          ])),
          if(widget.onOpenTab!=null&&wide)TextButton.icon(
            key:const ValueKey('pos-open-tab'),onPressed:widget.onOpenTab,
            icon:const Icon(Icons.open_in_new,size:18),label:const Text('Mở quầy bán')),
          IconButton(key:const ValueKey('pos-refresh-facts'),tooltip:'Làm mới giá, tồn và ca bán (F6)',
            onPressed:_canRefreshFacts?()=>unawaited(_refreshFacts()):null,
            icon:const Icon(Icons.refresh)),
          IconButton(key:const ValueKey('pos-settings'),tooltip:'Chọn chi nhánh, kho, bảng giá',
            onPressed:()=>setState(()=>_configOpen=!_configOpen),
            icon:Icon(_configOpen?Icons.expand_less:Icons.tune)),
        ]),
        if(wide)Text('F2 Tìm hàng · F4 Giỏ mới · F6 Làm mới · F8 Thanh toán',
          key:const ValueKey('pos-keyboard-help'),maxLines:2,
          style:TextStyle(color:palette.muted,fontSize:11)),

        if(!keyboardOpen)Padding(padding:const EdgeInsets.only(top:5),child:Wrap(
          crossAxisAlignment:WrapCrossAlignment.center,spacing:8,runSpacing:4,children:[
            Text(_shift==null?'Chưa mở ca':('Đang bán · '+(_shift?['counterName']?.toString()??'Quầy')),
              style:TextStyle(fontSize:12,color:palette.muted)),
            if(_shift==null)TextButton.icon(
              key:const ValueKey('pos-open-shift'),onPressed:!_canConfigure?null:_openShift,
              icon:const Icon(Icons.play_circle_outline),label:const Text('Mở ca bán')),
            if(_shift!=null)TextButton.icon(
              key:const ValueKey('pos-close-shift'),
              onPressed:!_canConfigure?null:_closeShift,
              icon:const Icon(Icons.stop_circle_outlined),label:const Text('Đóng ca')),
            TextButton.icon(key:const ValueKey('pos-history'),
              onPressed:_busyAction||_scanCount>0||_paymentDialogOpen?null:_showHistory,
              icon:const Icon(Icons.history),label:const Text('Lịch sử quầy')),
            if(_lastReceipt!=null)TextButton.icon(
              key:const ValueKey('pos-last-receipt'),
              onPressed:()=>_showReceipt(_lastReceipt!),icon:const Icon(Icons.receipt_long_outlined),
              label:const Text('Phiếu vừa bán')),
            if(_lastReceipt!=null&&_lastReceipt!['returnId']==null&&
                _lastReceipt!['returnStatus']!='PARTIAL'&&
                _lastReceipt!['returnStatus']!='RETURNED'&&_shift!=null)TextButton(
              key:const ValueKey('pos-return-last'),
              onPressed:!_canConfigure?null:_returnLastSale,
              child:const Text('Hoàn toàn bộ')),
            if(_lastReceipt?['lines'] is List&&_lastReceipt!['returnId']==null&&
                _lastReceipt!['returnStatus']!='RETURNED'&&_shift!=null)TextButton(
              key:const ValueKey('pos-partial-return-last'),
              onPressed:!_canConfigure?null:()=>_returnPartialSale(_lastReceipt!),
              child:const Text('Hoàn theo dòng')),
          ])),
        if(_posError!=null)Text(_posError!,style:TextStyle(color:palette.danger,fontSize:12)),
        if(_localBlocked&&!keyboardOpen)Wrap(spacing:6,children:[
          if(_register!=null&&_pendingCheckout==null)TextButton(
            key:const ValueKey('pos-basket-retry-save'),
            onPressed:_savingCount==0&&!_loading?_queueSave:null,child:const Text('Thử lưu lại')),
          TextButton(key:const ValueKey('pos-basket-reload'),
            onPressed:_savingCount==0&&!_loading&&!_busyAction&&_scanCount==0&&!_preparingWalkIn?_reloadBaskets:null,
            child:const Text('Tải lại giỏ đã lưu')),
        ]),
        if(_configOpen)Padding(padding:const EdgeInsets.only(top:8),
          child:LayoutBuilder(builder:(context,size){
            final compact=size.maxWidth<700;
            final fieldWidth=compact?size.maxWidth:(size.maxWidth-24)/4;
            return Wrap(spacing:8,runSpacing:6,children:[
              SizedBox(width:fieldWidth,child:_selector('Chi nhánh',_branch,_branches,
                (value)=>unawaited(_loadBranch(value)))),
              SizedBox(width:fieldWidth,child:_selector('Kho bán',_warehouse,_warehouses,
                (value)=>unawaited(_setWarehouse(value)))),
              SizedBox(width:fieldWidth,child:_selector('Bảng giá',_priceList,_priceLists,_changePriceList)),
              SizedBox(width:fieldWidth,child:_selector('Khách hàng',_walkIn,_customers,(id){
                setState((){++_customerChoiceVersion;_walkIn=id;});_queueSave();unawaited(_quote());
              })),
            ]);
          })),
        const SizedBox(height:8),
        Padding(padding:const EdgeInsets.only(top:4),child:Wrap(spacing:8,runSpacing:4,crossAxisAlignment:WrapCrossAlignment.center,children:[
           TextButton.icon(key:const ValueKey('pos-walk-in-quick'),
             onPressed:_branch==null||_register==null||!_canConfigure||_preparingWalkIn||!_hasSalesGrant
               ?null:()=>unawaited(_chooseWalkIn()),
             icon:const Icon(Icons.person_outline,size:18),
             label:Text(_preparingWalkIn?'Đang chuẩn bị…':'Khách lẻ')),
           if(_walkIn!=null)Text(_walkIn==_canonicalWalkIn?'Đang chọn khách lẻ':
             (_customers.where((c)=>c['id']==_walkIn).firstOrNull?['name']?.toString()??'Khách đã lưu'),
             style:TextStyle(color:palette.muted,fontSize:12)),
         ])),
         const SizedBox(height:8),
 
          Expanded(child:wide
            ?Row(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
                Expanded(flex:6,child:_catalogPanel(palette,true,keyboardOpen)),
                const SizedBox(width:12),
                VerticalDivider(width:1,color:palette.border),
                const SizedBox(width:12),
                Expanded(flex:4,child:_basketPanel(palette,keyboardOpen)),
              ])
            :Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
                _catalogPanel(palette,false,keyboardOpen),
                Expanded(child:_basketPanel(palette,keyboardOpen)),
              ])),
        ]),
      ))));
    });
  }

  Widget _selector(String label,String? value,List<Map<String,dynamic>> rows,
      void Function(String) onChanged)=>DropdownButtonFormField<String>(
    key:ValueKey('pos-select-'+label+'-'+(value??'')),initialValue:rows.any((x)=>x['id']==value)?value:null,
    isExpanded:true,decoration:InputDecoration(labelText:label,isDense:true,
      border:const OutlineInputBorder()),
    items:rows.map((x)=>DropdownMenuItem<String>(value:x['id'] as String,
      child:Text(x['name']?.toString()??x['code']?.toString()??'—',
        maxLines:1,overflow:TextOverflow.ellipsis))).toList(),
    onChanged:_canConfigure?(value){if(value!=null)onChanged(value);}:null,
  );
}
