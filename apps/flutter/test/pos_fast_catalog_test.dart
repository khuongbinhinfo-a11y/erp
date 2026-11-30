import 'dart:convert';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:erp_distribution/local/local_driver.dart';
import 'package:erp_distribution/local/local_store.dart';
import 'package:erp_distribution/ui/identity_client.dart';
import 'package:erp_distribution/ui/erp_tokens.dart';
import 'package:erp_distribution/ui/pos_keyboard_actions.dart';
import 'package:erp_distribution/ui/retail_pos_workspace.dart';

class _Memory implements AtomicLocalDriver {
  final rows=<String,String>{};
  @override Future<String?> read(String key)async=>rows[key];
  @override Future<void> write(String key,String value)async{rows[key]=value;}
  @override Future<void> remove(String key)async{rows.remove(key);}
  @override Future<bool> compareAndSwap(String key,String? expected,String? next)async{
    if(rows[key]!=expected)return false;
    if(next==null){rows.remove(key);}else{rows[key]=next;}
    return true;
  }
}
const b='00000000-0000-4000-8000-000000000001';
const c='00000000-0000-4000-8000-000000000002';
const s='00000000-0000-4000-8000-000000000003';
const p='00000000-0000-4000-8000-000000000004';
const l='00000000-0000-4000-8000-000000000005';
const w='00000000-0000-4000-8000-000000000009';
void main(){
  testWidgets('keyboard ignores repeats, Enter, disabled callbacks and covered routes',(tester)async{
    var searches=0,creates=0,payments=0;
    late BuildContext routeContext;
    await tester.pumpWidget(MaterialApp(home:Scaffold(body:Builder(builder:(context){
      routeContext=context;
      return PosKeyboardActions(onSearch:()=>searches++,onNewBasket:()=>creates++,
        onCheckout:()=>payments++,child:const SizedBox.expand());
    }))));
    await tester.pumpAndSettle();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.f2);
    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.f2);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.f2);
    expect(searches,1);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    expect(payments,0);
    final dialog=showDialog<void>(context:routeContext,builder:(ctx)=>AlertDialog(
      title:const Text('Đang xác nhận'),actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Đóng'))]));
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.f4);
    await tester.sendKeyEvent(LogicalKeyboardKey.f8);
    expect(creates,0);expect(payments,0);
    await tester.tap(find.text('Đóng'));await tester.pumpAndSettle();await dialog;
    await tester.pumpWidget(const MaterialApp(home:Scaffold(body:PosKeyboardActions(child:SizedBox.expand()))));
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.f4);
    await tester.sendKeyEvent(LogicalKeyboardKey.f8);
    expect(creates,0);expect(payments,0);
  });

  testWidgets('POS shows facts before add; F2 F4 F6 F8 share touch guards without posting',(tester)async{
    var price='12000',available='17';
    final calls=<String>[];
    http.Response reply(Map<String,dynamic> value,[int status=200])=>http.Response(
      jsonEncode(value),status,headers:{'content-type':'application/json; charset=utf-8'});
    final identity=IdentitySession(actorId:c,token:'mock-token',installationId:'test-installation',
      expiresAt:DateTime.now().add(const Duration(hours:1)),grants:const[
        IdentityGrant(roleId:'sales',permission:'orders.create',branchId:b),
        IdentityGrant(roleId:'catalog',permission:'catalog.read',branchId:b),
        IdentityGrant(roleId:'stock',permission:'inventory.read',branchId:b,warehouseId:w),
      ]);
    final client=ErpIdentityClient(apiOrigin:'https://erp.example.test',localStore:ErpLocalStore(_Memory()),
      httpClient:MockClient((request)async{
        calls.add(request.method+' '+request.url.path);
        switch(request.url.path){
          case '/v1/catalog/branches':return reply({'items':[{'id':b,'name':'Chi nhánh','active':true}]});
          case '/v1/catalog/warehouses':return reply({'items':[{'id':w,'name':'Kho chính','active':true}]});
          case '/v1/catalog/customers':return reply({'items':[{'id':c,'name':'Khách lẻ','active':true}]});
          case '/v1/catalog/price-lists':return reply({'items':[{'id':l,'name':'Bán lẻ','code':'RETAIL','active':true}]});
          case '/v1/sales/entry-settings':return reply({'settings':{'walkInCustomer':{'id':c,'name':'Khách lẻ','active':true}}});
          case '/v1/pos/shifts/current':return reply({'shift':{'id':'00000000-0000-4000-8000-000000000011','counterName':'Quầy','status':'OPEN'}});
          case '/v1/catalog/r1/skus':return reply({'items':[{'id':s,'productId':p,'productName':'Sản phẩm thử','code':'SKU-1','unitCode':'cái','barcode':'8930000000001','active':true}]});
          case '/v1/catalog/products/$p/media':return reply({'items':[]});
          case '/v1/catalog/r1/resolve':
            final body=jsonDecode(request.body) as Map<String,dynamic>;
            expect(body['quantity'],'1');expect(body['customerId'],c);expect(body['priceListId'],l);
            return reply({'quote':{'sellSkuId':s,'productId':p,'customerId':c,'priceListId':l,
              'quantity':'1','currency':'VND','unitPrice':price,'unitCode':'cái','conversionToBase':'1',
              'priceSignature':'advisory-only'}});
          case '/v1/inventory/stock-scopes':
            expect(request.url.queryParameters['warehouseId'],w);
            expect(request.url.queryParameters['productId'],p);
            return reply({'stock':{'available':available}});
          case '/v1/sales/quote':
            final body=jsonDecode(request.body) as Map<String,dynamic>;
            final rows=(body['lines'] as List).cast<Map>();
            final total=(BigInt.parse(rows.first['quantity'] as String)*BigInt.parse(price)).toString();
            return reply({'quote':{'lines':[{'sellSkuId':s,'unitPrice':price,'lineTotal':total,
              'priceSignature':'basket-signature'}],'grandTotal':total}});
          default:return reply({'error':{'code':'NOT_FOUND','message':'Không có'}},404);
        }
      }));
    addTearDown(client.dispose);
    tester.view.devicePixelRatio=1;tester.view.physicalSize=const Size(1100,820);
    addTearDown(tester.view.resetDevicePixelRatio);addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(MaterialApp(theme:erpTheme(touch:false),
      home:Scaffold(body:RetailPosWorkspace(client:client,session:identity))));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('pos-cart')),findsNothing);
    expect(find.text('12,000 ₫ / cái'),findsOneWidget);
    expect(find.text('Khả dụng: 17 cái'),findsOneWidget);
    expect(find.byKey(const ValueKey('pos-keyboard-help')),findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.f8);await tester.pumpAndSettle();
    expect(find.byType(AlertDialog),findsNothing,reason:'Empty cart cannot pay from a shortcut');
    await tester.sendKeyEvent(LogicalKeyboardKey.f2);await tester.pump();
    expect(tester.widget<TextField>(find.byKey(const ValueKey('pos-sku-search'))).focusNode!.hasFocus,isTrue);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.f4);await tester.pumpAndSettle();
    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.f4);await tester.pumpAndSettle();
    await tester.sendKeyUpEvent(LogicalKeyboardKey.f4);
    expect(find.byType(ChoiceChip),findsNWidgets(2));
    expect(tester.widget<ChoiceChip>(find.byKey(const ValueKey('pos-basket-basket-2'))).selected,isTrue);
    await tester.tap(find.byKey(const ValueKey('pos-grid-item-$s')));await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.f8);await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('pos-confirm-payment')),findsOneWidget);
    final before=calls.length;
    await tester.sendKeyEvent(LogicalKeyboardKey.f4);
    await tester.sendKeyEvent(LogicalKeyboardKey.f6);
    await tester.sendKeyEvent(LogicalKeyboardKey.f8);
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog),findsOneWidget);expect(calls.length,before);
    await tester.tap(find.text('Quay lại'));await tester.pumpAndSettle();
    expect(find.byType(ChoiceChip),findsNWidgets(2));
    price='15000';available='5';
    await tester.sendKeyEvent(LogicalKeyboardKey.f6);await tester.pumpAndSettle();
    // The catalogue and basket both display a unit price. Verify each surface
    // explicitly instead of assuming that price text is globally unique.
    final advisory=find.byKey(const ValueKey('pos-price-$s'));
    expect(advisory,findsOneWidget);
    expect(tester.widget<Text>(advisory).data,'15,000 ₫ / cái');
    expect(find.descendant(of:find.byKey(const ValueKey('pos-cart')),
      matching:find.text('15,000 ₫ / cái')),findsOneWidget);
    expect(tester.widget<Text>(find.byKey(const ValueKey('pos-grand-total'))).data,'15,000 ₫');
    expect(find.text('Khả dụng: 5 cái'),findsOneWidget);
    expect(calls.where((x)=>x.contains('/v1/pos/checkouts')),isEmpty);
    final photos=calls.where((x)=>x.contains('/media')).length;
    tester.view.physicalSize=const Size(360,820);await tester.pumpAndSettle();
    final search=find.byKey(const ValueKey('pos-sku-search'));
    await tester.enterText(search,'SKU-1');await tester.pump(const Duration(milliseconds:250));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('pos-price-$s')),findsOneWidget);
    expect(find.byKey(const ValueKey('pos-stock-$s')),findsOneWidget);
    expect(calls.where((x)=>x.contains('/media')).length,photos);
    for(final width in <double>[320,360,430,768,1100]){
      tester.view.physicalSize=Size(width,820);await tester.pumpAndSettle();
      expect(tester.takeException(),isNull,reason:'POS facts width $width');
    }
    await tester.pumpWidget(const SizedBox.shrink());await tester.pumpAndSettle();
  });
}
