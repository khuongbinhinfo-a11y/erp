import 'package:flutter_test/flutter_test.dart';
import 'package:erp_distribution/local/local_driver.dart';
import 'package:erp_distribution/local/local_store.dart';
import 'package:erp_distribution/local/retail_cart_register.dart';

class _Driver implements AtomicLocalDriver {
  final rows=<String,String>{};
  bool loseAck=false;
  @override Future<String?> read(String key)async=>rows[key];
  @override Future<void> write(String key,String value)async{rows[key]=value;}
  @override Future<void> remove(String key)async{rows.remove(key);}
  @override Future<bool> compareAndSwap(String key,String? expected,String? next)async{
    if(rows[key]!=expected)return false;
    if(next==null){rows.remove(key);}else{rows[key]=next;}
    if(loseAck){loseAck=false;throw StateError('Lost local ACK');}
    return true;
  }
}
const scope=LocalScope(origin:'https://erp.example',installation:'i',actor:'a',branch:'b',warehouse:'w');
const other=LocalScope(origin:'https://erp.example',installation:'i',actor:'other',branch:'b',warehouse:'w');
const otherWarehouse=LocalScope(origin:'https://erp.example',installation:'i',actor:'a',branch:'b',warehouse:'x');
Future<RetailCartRegister> open(ErpLocalStore store,[LocalScope s=scope])=>
  RetailCartRegister.open(store,s,defaultCustomer:'guest',defaultPrice:'retail');
List<Map<String,dynamic>> lines(String id,String qty)=>[{'sku':{'id':id,'productName':id},'quantity':qty}];
Map<String,dynamic> command(String id,String qty,{String key='same-key',String customer='guest',String price='retail'})=>
  {'key':key,'body':{'branchId':'b','warehouseId':'w','customerId':customer,
    'priceListId':price,'shiftId':'shift','cashReceived':'1000','bankAmount':'0',
    'lines':[{'sellSkuId':id,'quantity':qty,'expectedPriceSignature':'signature'}]}};
const paid=<String,dynamic>{'id':'receipt','total':'1000','paymentStatus':'PAID','deliveryStatus':'DELIVERED'};
void main(){
  test('independent carts restore active id, customer and price after restart',()async{
    final store=ErpLocalStore(_Driver()),reg=await open(store);
    await reg.saveActive(reg.activeId,customer:'c1',price:'p1',lines:lines('one','2'));
    final a=reg.activeId;
    await reg.add(customer:'c2',price:'p2');
    final b=reg.activeId;
    await reg.saveActive(b,customer:'c2',price:'p2',lines:lines('two','3'));
    final restored=await open(store);
    expect(restored.activeId,b);
    expect(restored.active['lines'],lines('two','3'));
    await restored.select(a);
    expect(restored.active['lines'],lines('one','2'));
    expect(restored.active['customerId'],'c1');
    expect(restored.active['priceListId'],'p1');
    expect((await open(store,other)).active['lines'],isEmpty);
    expect((await open(store,otherWarehouse)).active['lines'],isEmpty);
  });
  test('stale tab cannot save, switch or submit retired basket; paid clears only bound cart',()async{
    final store=ErpLocalStore(_Driver()),reg=await open(store);
    final a=reg.activeId;
    await reg.saveActive(a,customer:'guest',price:'retail',lines:lines('a','1'));
    await reg.add(customer:'guest',price:'retail');
    final b=reg.activeId;
    await reg.saveActive(b,customer:'guest',price:'retail',lines:lines('b','2'));
    final stale=await open(store);
    await reg.beginCheckout(command('b','2'));
    await expectLater(stale.beginCheckout(command('b','2',key:'another')),throwsA(isA<LocalRecoveryConflict>()));
    await expectLater(stale.saveActive(b,customer:'guest',price:'retail',lines:lines('b','3')),throwsA(isA<LocalRecoveryConflict>()));
    final recovered=await open(store);
    expect(recovered.pending?['basketId'],b);
    expect(recovered.pending?['key'],'same-key');
    await expectLater(recovered.select(a),throwsA(isA<LocalRecoveryConflict>()));
    await expectLater(recovered.discard(customer:'guest',price:'retail'),throwsA(isA<LocalRecoveryConflict>()));
    await recovered.finishCheckout('same-key',paid,customer:'guest',price:'retail');
    final after=await open(store);
    expect(after.pending,isNull);
    expect(after.activeId,a);
    expect(after.active['lines'],lines('a','1'));
    expect(after.baskets.length,1);
    await expectLater(stale.beginCheckout(command('b','2',key:'late')),throwsA(isA<LocalRecoveryConflict>()));
  });
  test('cancel retains basket, invalid receipts and wrong keys never retire intent',()async{
    final store=ErpLocalStore(_Driver()),reg=await open(store);
    await reg.saveActive(reg.activeId,customer:'guest',price:'retail',lines:lines('a','1'));
    await expectLater(reg.beginCheckout(command('a','2')),throwsFormatException);
    await reg.beginCheckout(command('a','1'));
    await expectLater(reg.finishCheckout('wrong',paid,customer:'guest',price:'retail'),throwsA(isA<LocalRecoveryConflict>()));
    await expectLater(reg.finishCheckout('same-key',{},customer:'guest',price:'retail'),throwsFormatException);
    await reg.finishCheckout('same-key',{'status':'CANCELED'},customer:'guest',price:'retail');
    final restored=await open(store);
    expect(restored.pending,isNull);
    expect(restored.active['lines'],lines('a','1'));
  });
  test('local lost ACK readback and atomic paid retirement survive process death',()async{
    final driver=_Driver(),store=ErpLocalStore(driver),reg=await open(store);
    await reg.saveActive(reg.activeId,customer:'guest',price:'retail',lines:lines('a','1'));
    driver.loseAck=true;
    await reg.beginCheckout(command('a','1'));
    final recovered=await open(store);
    expect(recovered.pending?['key'],'same-key');
    driver.loseAck=true;
    await recovered.finishCheckout('same-key',paid,customer:'guest',price:'retail');
    final restarted=await open(store);
    expect(restarted.pending,isNull);
    expect(restarted.active['lines'],isEmpty);
    expect(restarted.activeId,isNot(reg.activeId));
  });
  test('legacy draft migrates once without guessing context and old checkout is fenced',()async{
    final store=ErpLocalStore(_Driver());
    await store.saveRetailCart(scope,{'lines':lines('old','2')});
    final reg=await open(store);
    expect(reg.active['lines'],lines('old','2'));
    expect(reg.active['customerId'],isNull);
    expect(reg.active['priceListId'],isNull);
    await expectLater(store.saveRetailPending(scope,command('old','2')),throwsStateError);
    await store.saveRetailCart(scope,{'lines':lines('obsolete','3')});
    expect((await open(store)).active['lines'],lines('old','2'));
  });
  test('legacy pending with divergent draft preserves both and pays only exact intent',()async{
    final store=ErpLocalStore(_Driver());
    await store.saveRetailCart(scope,{'lines':lines('unrelated','7')});
    final original=command('sold','2');
    await store.saveRetailPending(scope,original);
    final reg=await open(store);
    expect(reg.pending?['key'],original['key']);
    expect(reg.pending?['body'],original['body']);
    expect(reg.active['lines'],[{'sku':{'id':'sold'},'quantity':'2'}]);
    expect(reg.baskets.length,2);
    await reg.finishCheckout('same-key',paid,customer:'guest',price:'retail');
    expect((await open(store)).active['lines'],lines('unrelated','7'));
  });
  test('basket cap and discard keep unique ids and never destroy sibling',()async{
    final store=ErpLocalStore(_Driver()),reg=await open(store);
    for(var i=1;i<RetailCartRegister.maxBaskets;i++){
      await reg.add(customer:'guest',price:'retail');
    }
    await expectLater(reg.add(customer:'guest',price:'retail'),throwsStateError);
    final discarded=reg.activeId;
    await reg.discard(customer:'guest',price:'retail');
    await reg.add(customer:'guest',price:'retail');
    expect(reg.activeId,isNot(discarded));
    expect(reg.baskets.length,RetailCartRegister.maxBaskets);
  });
}
