import 'dart:convert';
import 'local_driver.dart';
import 'local_store.dart';

/// One atomic record per verified POS scope contains all drafts and the
/// exact checkout command. The server alone decides whether payment posted.
/// The previous command key is deliberately reused as the CAS fence: an
/// older app/tab cannot reserve another checkout against a migrated scope.
class RetailCartRegister {
  static const maxBaskets=12;
  static const _schema=2;
  final AtomicLocalDriver _driver;
  final LocalScope scope;
  String _raw;
  RetailCartRegister._(this._driver,this.scope,this._raw){
    _validate(_data,scope);
  }

  static String _key(LocalScope scope,String type)=>
    jsonEncode([scope.prefix,type,'current']);
  String get _path=>_key(scope,'retail-pos-command');
  static Map<String,dynamic> _map(Object? value)=>Map<String,dynamic>.from(value as Map);
  Map<String,dynamic> get _data=>_map(jsonDecode(_raw));
  List<Map<String,dynamic>> get baskets=>(_data['baskets'] as List).map(_map).toList();
  String get activeId=>_data['activeId'] as String;
  Map<String,dynamic> get active=>baskets.singleWhere((x)=>x['id']==activeId);
  Map<String,dynamic>? get pending {
    final value=_data['pending'];
    return value==null?null:_map(value);
  }

  static Map<String,dynamic> _basket(int number,String? customer,String? price,
      List<Map<String,dynamic>> lines)=>{'id':'basket-$number','number':number,
    'customerId':customer,'priceListId':price,'lines':lines};
  static List<Map<String,dynamic>> _lines(Object? value){
    final rows=(value as List).map(_map).toList();
    if(rows.length>30)throw const FormatException('Too many POS lines');
    final ids=<String>{};
    for(final row in rows){
      final sku=_map(row['sku']),id=sku['id'],qty=row['quantity'];
      if(id is! String||id.isEmpty||qty is! String||qty.isEmpty||!ids.add(id)){
        throw const FormatException('Invalid POS draft line');
      }
    }
    return rows;
  }
  static List<Map<String,dynamic>> _intentLines(Map<String,dynamic> body)=>
    (body['lines'] as List).map(_map).toList();
  static bool _sameLines(List<Map<String,dynamic>> draft,List<Map<String,dynamic>> intent){
    if(draft.length!=intent.length)return false;
    for(var i=0;i<draft.length;i++){
      if(_map(draft[i]['sku'])['id']!=intent[i]['sellSkuId']||
          draft[i]['quantity']!=intent[i]['quantity'])return false;
    }
    return true;
  }
  static void _validateCommand(Map<String,dynamic> command,Map<String,dynamic> basket,
      LocalScope scope){
    final body=_map(command['body']),key=command['key'];
    final lines=_intentLines(body);
    if(key is! String||key.isEmpty||command['basketId']!=basket['id']||
        body['branchId']!=scope.branch||body['warehouseId']!=scope.warehouse||
        body['customerId']!=basket['customerId']||body['priceListId']!=basket['priceListId']||
        body['customerId'] is! String||body['priceListId'] is! String||
        lines.isEmpty||!_sameLines(_lines(basket['lines']),lines)||
        lines.any((x)=>x['expectedPriceSignature'] is! String)){
      throw const FormatException('Checkout does not match saved POS basket');
    }
  }
  static void _validate(Map<String,dynamic> data,LocalScope scope){
    if(data['schema']!=_schema||data['revision'] is! int||
        data['nextNumber'] is! int||data['activeId'] is! String){
      throw const FormatException('Unknown POS register');
    }
    final baskets=(data['baskets'] as List).map(_map).toList();
    if(baskets.isEmpty||baskets.length>maxBaskets)throw const FormatException('Invalid POS basket count');
    final ids=<String>{};
    for(final b in baskets){
      final id=b['id'],number=b['number'];
      if(number is! int||number<1||number>=(data['nextNumber'] as int)||
          id!='basket-$number'||!ids.add(id as String)||
          (b['customerId']!=null&&b['customerId'] is! String)||
          (b['priceListId']!=null&&b['priceListId'] is! String)){
        throw const FormatException('Invalid POS basket identity');
      }
      _lines(b['lines']);
    }
    if(!ids.contains(data['activeId']))throw const FormatException('Missing active POS basket');
    if(data['pending']!=null){
      _validateCommand(_map(data['pending']),baskets.singleWhere((b)=>b['id']==data['activeId']),scope);
    }
  }

  /// One-way local migration. The old draft has no saved price/customer
  /// context: require explicit selection instead of guessing on nonempty
  /// legacy carts. An old pending intent is preserved byte-for-byte (body
  /// and key) and bound to its own reconstructed basket when necessary.
  static Future<RetailCartRegister> open(ErpLocalStore store,LocalScope scope,
      {required String? defaultCustomer,required String? defaultPrice})async{
    final driver=store.driver;
    if(driver is! AtomicLocalDriver)throw StateError('Atomic POS storage required');
    final path=_key(scope,'retail-pos-command'),legacyPath=_key(scope,'retail-pos-cart');
    for(var attempt=0;attempt<12;attempt++){
      final before=await driver.read(path);
      final old=before==null?null:_map(jsonDecode(before));
      if(old?['schema']==_schema)return RetailCartRegister._(driver,scope,before!);
      if(old!=null&&old.containsKey('schema'))throw const FormatException('Unknown POS register version');
      final legacyRaw=await driver.read(legacyPath);
      final legacy=legacyRaw==null?<Map<String,dynamic>>[]:_lines(_map(jsonDecode(legacyRaw))['lines']);
      final baskets=<Map<String,dynamic>>[];
      Map<String,dynamic>? pending;
      var nextNumber=1;
      if(old!=null){
        final body=_map(old['body']),intent=_intentLines(body);
        final matching=_sameLines(legacy,intent);
        final recovered=matching?legacy:intent.map((line){
          final id=line['sellSkuId'];
          final previous=legacy.where((x)=>_map(x['sku'])['id']==id).firstOrNull;
          return <String,dynamic>{'sku':previous==null?{'id':id}:previous['sku'],
            'quantity':line['quantity']};
        }).toList();
        final b=_basket(nextNumber++,body['customerId'] as String?,body['priceListId'] as String?,recovered);
        baskets.add(b);
        pending={...old,'basketId':b['id']};
        if(!matching&&legacy.isNotEmpty)baskets.add(_basket(nextNumber++,null,null,legacy));
      }else{
        baskets.add(_basket(nextNumber++,legacy.isEmpty?defaultCustomer:null,
          legacy.isEmpty?defaultPrice:null,legacy));
      }
      final state=<String,dynamic>{'schema':_schema,'revision':1,
        'nextNumber':nextNumber,'activeId':baskets.first['id'],'baskets':baskets,'pending':pending};
      _validate(state,scope);
      final after=jsonEncode(state);
      if(await driver.compareAndSwap(path,before,after)){
        // Once the migration is committed, only the envelope is authoritative.
        // A leftover legacy draft cannot be restored or submitted by this app.
        if(legacyRaw!=null){
          try{await driver.compareAndSwap(legacyPath,legacyRaw,null);}catch(_){}
        }
        return RetailCartRegister._(driver,scope,after);
      }
    }
    throw const LocalRecoveryConflict();
  }

  Future<void> _write(Map<String,dynamic> data)async{
    data['revision']=(_data['revision'] as int)+1;
    _validate(data,scope);
    final before=_raw,after=jsonEncode(data);
    try{
      if(await _driver.compareAndSwap(_path,before,after)){_raw=after;return;}
    }catch(_){
      // Local commit acknowledgement may be lost. Accept only exact readback.
      if(await _driver.read(_path)==after){_raw=after;return;}
      rethrow;
    }
    if(await _driver.read(_path)==after){_raw=after;return;}
    throw const LocalRecoveryConflict();
  }
  void _assertEditable(){
    if(pending!=null)throw const LocalRecoveryConflict();
  }
  Future<void> saveActive(String id,{required String? customer,required String? price,
      required List<Map<String,dynamic>> lines})async{
    _assertEditable();
    if(id!=activeId)throw const LocalRecoveryConflict();
    final data=_data,rows=baskets;
    final index=rows.indexWhere((b)=>b['id']==id);
    rows[index]=_basket(rows[index]['number'] as int,customer,price,_lines(lines));
    await _write({...data,'baskets':rows});
  }
  Future<void> select(String id)async{
    _assertEditable();
    if(id==activeId)return;
    if(!baskets.any((b)=>b['id']==id))throw const LocalRecoveryConflict();
    await _write({..._data,'activeId':id});
  }
  Future<void> add({required String? customer,required String? price})async{
    _assertEditable();
    final data=_data,rows=baskets,n=data['nextNumber'] as int;
    if(rows.length>=maxBaskets)throw StateError('POS basket limit');
    final b=_basket(n,customer,price,[]);
    await _write({...data,'baskets':[...rows,b],'activeId':b['id'],'nextNumber':n+1});
  }
  Map<String,dynamic> _removeActive(Map<String,dynamic> data,{required String? customer,required String? price}){
    final rows=baskets.where((b)=>b['id']!=activeId).toList();
    var n=data['nextNumber'] as int;
    if(rows.isEmpty)rows.add(_basket(n++,customer,price,[]));
    return {...data,'baskets':rows,'activeId':rows.first['id'],'nextNumber':n,'pending':null};
  }
  Future<void> discard({required String? customer,required String? price})async{
    _assertEditable();
    await _write(_removeActive(_data,customer:customer,price:price));
  }
  Future<void> beginCheckout(Map<String,dynamic> command)async{
    _assertEditable();
    final bound={...command,'basketId':activeId};
    _validateCommand(bound,active,scope);
    await _write({..._data,'pending':bound});
  }
  /// PAID removes exactly the submitted basket in the same CAS as command
  /// retirement. CANCELED retains its lines. No separate draft-clear window.
  Future<void> finishCheckout(String key,Map<String,dynamic> outcome,
      {required String? customer,required String? price})async{
    final command=pending;
    if(command==null||command['key']!=key||command['basketId']!=activeId){
      throw const LocalRecoveryConflict();
    }
    if(outcome['status']=='CANCELED'){
      await _write({..._data,'pending':null});
      return;
    }
    if(outcome['paymentStatus']!='PAID'||outcome['deliveryStatus']!='DELIVERED'||
        outcome['total'] is! String||outcome['id'] is! String){
      throw const FormatException('Unverified POS outcome');
    }
    await _write(_removeActive(_data,customer:customer,price:price));
  }
}
