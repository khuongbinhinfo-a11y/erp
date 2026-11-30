import 'dart:convert';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:erp_distribution/ui/company_workspace.dart';
import 'package:erp_distribution/ui/sales_workspace.dart';
import 'package:erp_distribution/ui/erp_tokens.dart';
import 'package:erp_distribution/ui/identity_client.dart';

const branch='00000000-0000-4000-8000-000000000001';
const user='00000000-0000-4000-8000-000000000002';
const customer='00000000-0000-4000-8000-000000000003';
const product='00000000-0000-4000-8000-000000000004';
const sellSku='00000000-0000-4000-8000-000000000007';
const priceList='00000000-0000-4000-8000-000000000005';
const order='00000000-0000-4000-8000-000000000006';
const rights=[
  IdentityGrant(roleId:'a',permission:'orders.read',branchId:branch),
  IdentityGrant(roleId:'b',permission:'orders.create',branchId:branch),
  IdentityGrant(roleId:'c',permission:'catalog.read',branchId:branch),
  IdentityGrant(roleId:'stock',permission:'inventory.read',branchId:branch,warehouseId:'00000000-0000-4000-8000-000000000009'),
];
IdentitySession loggedIn()=>IdentitySession(actorId:user,token:'local-test-token',
  expiresAt:DateTime.now().add(const Duration(hours:1)),grants:rights);

void main(){

  testWidgets('Completed and debt stages keep distinct light/dark colors and filter membership',(tester)async{
    const debtId='00000000-0000-4000-8000-000000000010';
    const confirmedId='00000000-0000-4000-8000-000000000011';
    Map<String,dynamic> fixture(String id,String number,String stock,String delivery,String payment)=>
      {'id':id,'documentNo':number,'customerName':'Khách $number','total':'12000',
       'status':'CONFIRMED','versionStatus':'CONFIRMED','revision':3,'deliveryChoice':'TRIP',
       'fulfillmentStatus':stock,'deliveryStatus':delivery,'paymentStatus':payment};
    final rows=[
      fixture(order,'SO-20261130-000001','COMPLETED','DELIVERED','PAID'),
      fixture(debtId,'SO-20261130-000002','COMPLETED','DELIVERED','PARTIAL'),
      fixture(confirmedId,'SO-20261130-000003','NOT_ALLOCATED','NOT_DISPATCHED','NOT_DUE'),
    ];
    final session=loggedIn();
    var writes=0;
    final client=ErpIdentityClient(apiOrigin:'https://erp.example.test',
      httpClient:MockClient((request)async{
        if(request.method!='GET')writes++;
        http.Response reply(Map<String,dynamic> data)=>http.Response(jsonEncode(data),200,
          headers:const {'content-type':'application/json; charset=utf-8'});
        if(request.url.path=='/v1/catalog/branches')
          return reply({'items':[{'id':branch,'name':'Chi nhánh chính'}]});
        if(request.url.path=='/v1/sales/orders')return reply({'items':rows});
        if(request.url.path=='/v1/sales/orders/$order')
          return reply({'order':{...rows.first,'lines':[],'history':[],
            'subtotal':'12000','discountTotal':'0','taxTotal':'0'}});
        return http.Response(jsonEncode({'error':{'code':'NOT_FOUND'}}),404);
      }));
    addTearDown(client.dispose);
    tester.view.devicePixelRatio=1;
    tester.view.physicalSize=const Size(1440,900);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    Widget app(bool dark)=>MaterialApp(theme:erpTheme(touch:false,dark:dark),
      home:Scaffold(body:SalesWorkspace(client:client,session:session)));
    Finder stage(String id)=>find.byKey(ValueKey('sales-stage-$id'));
    Text stageText(String id)=>tester.widget<Text>(find.descendant(
      of:stage(id),matching:find.byType(Text)));
    await tester.pumpWidget(app(false));
    await tester.pumpAndSettle();
    expect(stageText(order).data,'Hoàn thành');
    expect(stageText(debtId).data,'Hoàn thành · Còn nợ');
    expect(stageText(confirmedId).data,'Đã xác nhận');
    final light=[for(final id in [order,debtId,confirmedId])stageText(id).style!.color];
    expect(light.toSet().length,3);
    await tester.pumpWidget(app(true));
    await tester.pumpAndSettle();
    final dark=[for(final id in [order,debtId,confirmedId])stageText(id).style!.color];
    expect(dark.toSet().length,3);
    for(var i=0;i<light.length;i++){expect(dark[i],isNot(light[i]));}
    await tester.tap(find.byKey(const ValueKey('sales-order-row-'+order)));
    await tester.pumpAndSettle();
    expect(find.text('Đơn: Hoàn thành'),findsOneWidget);
    expect(find.descendant(of:find.byKey(const ValueKey('sales-preview-full')),
      matching:find.text('In')),findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('sales-status-filter-all')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Hoàn thành').last);
    await tester.pumpAndSettle();
    expect(stage(order),findsOneWidget);
    expect(stage(debtId),findsNothing);
    expect(stage(confirmedId),findsNothing);
    await tester.tap(find.byKey(const ValueKey('sales-status-filter-completed')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Còn nợ').last);
    await tester.pumpAndSettle();
    expect(stage(order),findsNothing);
    expect(stage(debtId),findsOneWidget);
    expect(stage(confirmedId),findsNothing);
    expect(writes,0);
    expect(tester.takeException(),isNull);
  });

  testWidgets('Desktop preview refreshes from canonical order after confirm, never mutates on select', (tester)async{
    var writes=0,details=0,confirmed=false;
    const previewWarehouse='00000000-0000-4000-8000-000000000009';
    final grants=[...rights,
      IdentityGrant(roleId:'confirm',permission:'orders.confirm',branchId:branch)];
    final client=ErpIdentityClient(apiOrigin:'https://erp.example.test',
      httpClient:MockClient((request)async{
        if(request.method!='GET')writes++;
        http.Response reply(Map<String,dynamic> data)=>http.Response(jsonEncode(data),200,
          headers:const {'content-type':'application/json; charset=utf-8'});
        if(request.url.path=='/v1/catalog/branches')
          return reply({'items':[{'id':branch,'name':'Chi nhánh chính'}]});
        if(request.url.path=='/v1/sales/orders')
          return reply({'items':[{'id':order,'documentNo':'SO-01',
            'customerName':'Khách A','total':'12000',
            'status':confirmed?'CONFIRMED':'DRAFT',
            'versionStatus':confirmed?'CONFIRMED':'DRAFT','revision':confirmed?2:1,
            'deliveryChoice':'MANUAL','fulfillmentStatus':'NOT_ALLOCATED',
            'deliveryStatus':'NOT_DISPATCHED','paymentStatus':'NOT_DUE'}]});
        if(request.url.path=='/v1/sales/orders/$order'){
          details++;
          return reply({'order':{'id':order,'documentNo':'SO-01',
            'customerName':'Khách A','total':'12000','subtotal':'12000',
            'discountTotal':'0','taxTotal':'0',
            'status':confirmed?'CONFIRMED':'DRAFT',
            'versionStatus':confirmed?'CONFIRMED':'DRAFT','revision':confirmed?2:1,
            'fulfillmentStatus':'NOT_ALLOCATED','deliveryStatus':'NOT_DISPATCHED',
            'paymentStatus':'NOT_DUE','shipping':{'deliveryChoice':'MANUAL',
              'warehouseName':'Kho chính','warehouseId':previewWarehouse},'lines':[{'sku':'SP01','productId':product,'productName':'Sản phẩm A',
              'unitCode':'cái','quantity':'2','unitPrice':'6000','lineTotal':'12000'}],
            'history':[]}});
        }
        if(request.url.path=='/v1/inventory/reservations'){
          expect(request.method,'GET');
          expect(request.url.queryParameters['productId'],product);
          expect(request.url.queryParameters['warehouseId'],previewWarehouse);
          expect(request.url.queryParameters['state'],'ACTIVE');
          return reply({'items':[
            {'orderId':order,'documentNo':'SO-01','quantityBase':'2.000000'},
            {'orderId':'00000000-0000-4000-8000-000000000010',
              'documentNo':'SO-02','quantityBase':'3.000000',
              'backorderedBase':'0.000000'}],
            'hasMore':false});
        }
        if(request.url.path=='/v1/sales/orders/$order/confirm'){
          expect(request.method,'POST');
          expect(request.headers['if-match'],'1');
          confirmed=true;
          return reply({'id':order,'revision':2,'status':'CONFIRMED'});
        }
        return http.Response(jsonEncode({'error':{'code':'NOT_FOUND'}}),404);
      }));
    addTearDown(client.dispose);
    tester.view.devicePixelRatio=1;
    tester.view.physicalSize=const Size(1440,900);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(MaterialApp(theme:erpTheme(touch:false),
      home:Scaffold(body:SalesWorkspace(client:client,session:IdentitySession(
        actorId:user,token:'preview-test-token',grants:grants,
        expiresAt:DateTime.now().add(const Duration(hours:1)))))));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('sales-split-view')),findsOneWidget);
    expect(find.byKey(const ValueKey('sales-delivery-filter-all')),findsOneWidget);
    expect(find.byKey(const ValueKey('sales-payment-filter-all')),findsOneWidget);
    expect(find.text('Chọn một đơn bên trái để xem trước chứng từ.'),findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('sales-order-row-'+order)));
    await tester.pumpAndSettle();
    expect(details,1);
    expect(find.byKey(const ValueKey('sales-preview-full')),findsOneWidget);
    expect(find.byKey(const ValueKey('sales-preview-document-table')),findsOneWidget);
    expect(find.text('Chi tiết đơn hàng'),findsOneWidget);
    expect(find.text('SỐ LƯỢNG'),findsOneWidget);
    expect(find.text('Sản phẩm A'),findsOneWidget);
    expect(find.byKey(const ValueKey('sales-preview-held-orders-0')),findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('sales-preview-held-orders-0')));
    await tester.pumpAndSettle();
    expect(find.text('SO-02'),findsOneWidget,
      reason:'Show another order holding stock, not a same-order entry');
    expect(find.text('Đã giữ: 3 · Chờ hàng: 0'),findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton,'Đóng'));
    await tester.pumpAndSettle();
    expect(find.text('Đơn: Đang lập'),findsOneWidget);
    expect(writes,0,reason:'Selecting an order must never mutate inventory or sales');
    await tester.tap(find.widgetWithText(FilledButton,'Xác nhận'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('sales-approve-confirm')));
    await tester.pumpAndSettle();
    expect(confirmed,isTrue);
    expect(writes,1);
    expect(details,greaterThanOrEqualTo(2),
      reason:'Refresh detail after mutation while user navigation is locked');
    expect(find.text('Đơn: Đã xác nhận'),findsOneWidget);
    expect(find.text('Đơn: Đang lập'),findsNothing);
    for(final label in ['Xuất','Nhập Trả','Hoàn Thành','Thu','Thu Đủ']){
      expect(find.text(label),findsOneWidget);
    }
  });

  testWidgets('T1 modern order saves canonical walk-in and pickup context', (tester)async{
    const warehouse='00000000-0000-4000-8000-000000000009';
    const walkId='00000000-0000-4000-8000-000000000010';
    final grants=[...rights, const IdentityGrant(roleId:'stock',permission:'inventory.read',
      branchId:branch,warehouseId:warehouse)];
    Map<String,dynamic>? posted;
    var prepares=0;
    final client=ErpIdentityClient(apiOrigin:'https://erp.example.test',
      httpClient:MockClient((request)async{
        http.Response reply(Map<String,dynamic> body,[int status=200])=>
          http.Response(jsonEncode(body),status,headers:{'content-type':'application/json; charset=utf-8'});
        final path=request.url.path;
        if(path=='/v1/catalog/branches')return reply({'items':[{'id':branch,'name':'Chi nhánh chính','code':'MAIN'}]});
        if(path=='/v1/catalog/customers')return reply({'items':[{'id':customer,'name':'Khách A','code':'KH01','active':true}]});
        if(path=='/v1/catalog/customers/$customer/locations')return reply({'items':[]});
        if(path=='/v1/catalog/r1/skus')return reply({'items':[{'id':sellSku,'productId':product,'sku':'P01','code':'P01','productName':'Hàng A','unitCode':'cai','active':true}]});
        if(path=='/v1/catalog/r1/channels')return reply({'items':[]});
        if(path=='/v1/catalog/price-lists')return reply({'items':[{'id':priceList,'name':'Giá bán','code':'SELL','active':true}]});
        if(path=='/v1/catalog/warehouses')return reply({'items':[{'id':warehouse,'name':'Kho chính','code':'MAIN'}]});
        if(path=='/v1/inventory/balances')return reply({'items':[]});
        if(path=='/v1/sales/entry-settings')return reply({'settings':{'deliveryChoice':'MANUAL','walkInCustomer':null}});
        if(path=='/v1/sales/walk-in'){
          prepares++;
          expect(request.headers['idempotency-key'],isNotEmpty);
          return reply({'customer':{'id':walkId,'code':'WALK-IN','name':'Khách lẻ','active':true}});
        }
        if(path=='/v1/sales/quote')return reply({'quote':{
          'lines':[{'sellSkuId':sellSku,'unitPrice':'12000','lineTotal':'12000',
          'normalizedBaseQuantity':'1.000000','trace':[],
          'priceSignature':'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb'}],
          'subtotal':'12000','discountTotal':'0','taxTotal':'0','grandTotal':'12000'}});
        if(path=='/v1/sales/orders'&&request.method=='POST'){
          posted=jsonDecode(request.body) as Map<String,dynamic>;
          return reply({'id':order,'status':'DRAFT','versionStatus':'DRAFT','revision':0,'total':'12000'},201);
        }
        if(path=='/v1/sales/orders')return reply({'items':[]});
        return reply({'error':{'code':'NOT_FOUND'}},404);
      }));
    addTearDown(client.dispose);
    tester.view.devicePixelRatio=1;
    tester.view.physicalSize=const Size(1280,900);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(MaterialApp(theme:erpTheme(touch:false),
      home:Scaffold(body:SalesWorkspace(client:client,session:IdentitySession(
        actorId:user,token:'test-token',expiresAt:DateTime.now().add(const Duration(hours:1)),grants:grants)))));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('sales-create')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('sales-delivery-MANUAL')),findsOneWidget);
    expect(find.byKey(const ValueKey('sales-remember-delivery')),findsOneWidget);
    expect(tester.widget<FilterChip>(find.byKey(const ValueKey('sales-remember-delivery'))).selected,isFalse);
    await tester.tap(find.byKey(const ValueKey('sales-walk-in')));
    await tester.pumpAndSettle();
    expect(prepares,1);
    expect(find.byKey(const ValueKey('sales-delivery-PICKUP')),findsOneWidget);
    // Optional walk-in details are collapsed in compact order mode.
    expect(find.byKey(const ValueKey('sales-walk-in-name')),findsNothing);
    await tester.tap(find.byKey(const ValueKey('sales-order-more-settings')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('sales-walk-in-name')),'Khách thử');
    await tester.enterText(find.byKey(const ValueKey('sales-sku-search')),'P01');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds:400));
    await tester.pumpAndSettle();
    final save=find.byKey(const ValueKey('sales-save'));
    expect(tester.widget<FilledButton>(save).onPressed,isNotNull);
    await tester.ensureVisible(save);
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(posted, isNotNull);
    expect(posted!['customerId'],walkId);
    final context=posted!['shipping'] as Map;
    expect(context['warehouseId'],warehouse);
    expect(context['customerMode'],'WALK_IN');
    expect(context['deliveryChoice'],'PICKUP');
    expect(context['collectionPolicy'],'COLLECT_ON_DELIVERY');
    expect(context['walkInName'],'Khách thử');
  });

  testWidgets('T1 historical inclusive VAT and per-unit discount remain unchanged on save', (tester)async{
    const warehouse='00000000-0000-4000-8000-000000000009';
    final grants=[...rights, const IdentityGrant(roleId:'stock',permission:'inventory.read',
      branchId:branch,warehouseId:warehouse),
      for(final permission in ['orders.price.override','orders.discount.override','orders.tax.override'])
        IdentityGrant(roleId:permission,permission:permission,branchId:branch)];
    Map<String,dynamic>? posted;
    Map<String,dynamic>? requoted;
    final client=ErpIdentityClient(apiOrigin:'https://erp.example.test',
      httpClient:MockClient((request)async{
        http.Response reply(Map<String,dynamic> body,[int status=200])=>
          http.Response(jsonEncode(body),status,headers:{'content-type':'application/json; charset=utf-8'});
        final path=request.url.path;
        if(path=='/v1/catalog/branches')return reply({'items':[{'id':branch,'name':'Chi nhánh chính','code':'MAIN'}]});
        if(path=='/v1/catalog/customers')return reply({'items':[{'id':customer,'name':'Khách A','code':'KH01','active':true}]});
        if(path=='/v1/catalog/customers/$customer/locations')return reply({'items':[]});
        if(path=='/v1/catalog/r1/skus')return reply({'items':[{'id':sellSku,'productId':product,'sku':'P01','code':'P01','productName':'Hàng A','unitCode':'cai','active':true}]});
        if(path=='/v1/catalog/r1/channels')return reply({'items':[]});
        if(path=='/v1/catalog/price-lists')return reply({'items':[{'id':priceList,'name':'Giá bán','code':'SELL','active':true}]});
        if(path=='/v1/catalog/warehouses')return reply({'items':[{'id':warehouse,'name':'Kho chính','code':'MAIN'}]});
        if(path=='/v1/inventory/balances')return reply({'items':[]});
        if(path=='/v1/sales/entry-settings')return reply({'settings':{'deliveryChoice':'MANUAL','walkInCustomer':null}});
        if(path=='/v1/sales/last-purchase')return reply({'price':{
          'unitPrice':'11000','taxRate':'10','taxMode':'INCLUSIVE',
          'discountMode':'PER_UNIT','discountValue':'1000','discountRate':'0'}});
        if(path=='/v1/sales/quote'){
          requoted=(jsonDecode(request.body)['lines'] as List).single as Map<String,dynamic>;
          return reply({'quote':{
            'lines':[{'sellSkuId':sellSku,'unitPrice':'11000','lineTotal':'10000',
            'normalizedBaseQuantity':'1.000000','trace':[],
            'priceSignature':'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb'}],
            'subtotal':'10000','discountTotal':'0','taxTotal':'0','grandTotal':'10000'}});
        }
        if(path=='/v1/sales/orders'&&request.method=='POST'){
          posted=jsonDecode(request.body) as Map<String,dynamic>;
          return reply({'id':order,'status':'DRAFT','versionStatus':'DRAFT','revision':0,'total':'12000'},201);
        }
        if(path=='/v1/sales/orders')return reply({'items':[]});
        return reply({'error':{'code':'NOT_FOUND'}},404);
      }));
    addTearDown(client.dispose);
    tester.view.devicePixelRatio=1;
    tester.view.physicalSize=const Size(1280,900);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(MaterialApp(theme:erpTheme(touch:false),
      home:Scaffold(body:SalesWorkspace(client:client,session:IdentitySession(
        actorId:user,token:'test-token',expiresAt:DateTime.now().add(const Duration(hours:1)),grants:grants)))));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('sales-create')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('sales-delivery-MANUAL')),findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('sales-sku-search')),'P01');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds:400));
    await tester.pumpAndSettle();
    final previous=find.byKey(const ValueKey('sales-last-price-0'));
    await tester.ensureVisible(previous);
    await tester.tap(previous);
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds:400));
    await tester.pumpAndSettle();
    expect(requoted?['taxMode'],'INCLUSIVE');
    expect(requoted?['discountMode'],'PER_UNIT');
    expect(requoted?['discountValue'],'1000');
    expect(requoted?['unitPrice'],'11000');
    final save=find.byKey(const ValueKey('sales-save'));
    expect(tester.widget<FilledButton>(save).onPressed,isNotNull);
    await tester.ensureVisible(save);
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(posted, isNotNull);
    final saved=(posted!['lines'] as List).single as Map;
    expect(saved['taxMode'],'INCLUSIVE');
    expect(saved['taxRate'],'10');
    expect(saved['discountMode'],'PER_UNIT');
    expect(saved['discountValue'],'1000');
    expect(saved['unitPrice'],'11000');
  });

  testWidgets('Công Ty orders uses authenticated data and plain Vietnamese status', (tester)async{
    var created=false;
    var createRequests=0;
    final observedKeys=<String?>[];
    final observedBodies=<String>[];
    String? postedKey;
    Map<String,dynamic>? posted;
    final calls=<String>[];
    final client=ErpIdentityClient(apiOrigin:'https://erp.example.test',
      httpClient:MockClient((request)async{
        calls.add(request.url.path);
        if(request.url.path=='/v1/sales/entry-settings')return http.Response(jsonEncode({'settings':{'deliveryChoice':'PICKUP'}}),200);
        if(request.url.path=='/v1/catalog/warehouses')return http.Response(jsonEncode({'items':[{'id':'00000000-0000-4000-8000-000000000009','code':'MAIN','name':'Kho chính'}]}),200);
        if(request.url.path=='/v1/inventory/balances')return http.Response(jsonEncode({'items':[]}),200);
        if(request.url.path=='/v1/catalog/branches'){
          return http.Response(jsonEncode({'items':[
            {'id':branch,'code':'MAIN','name':'Chi nhánh chính'}]}),200);
        }
        if(request.url.path=='/v1/catalog/customers'){
          return http.Response(jsonEncode({'items':[
            {'id':customer,'code':'KH01','name':'Khách hàng A','active':true}]}),200);
        }
        if(request.url.path=='/v1/catalog/products'){
          return http.Response(jsonEncode({'items':[
            {'id':product,'code':'P01','name':'Hàng A','active':true}]}),200);
        }
        if(request.url.path=='/v1/catalog/r1/skus'){
          return http.Response(jsonEncode({'items':[
            {'id':sellSku,'productId':product,'sku':'P01','code':'P01',
             'productName':'Hàng A','unitCode':'cai','active':true}]}),200);
        }
        if(request.url.path=='/v1/catalog/r1/channels'){
          return http.Response(jsonEncode({'items':[]}),200);
        }
        if(request.url.path=='/v1/sales/quote'){
          final req=jsonDecode(request.body) as Map<String,dynamic>;
          expect(req['customerId'],customer);
          expect((req['lines'] as List).single['sellSkuId'],sellSku);
          return http.Response(jsonEncode({'quote':{
            'lines':[{
              'sellSkuId':sellSku,'unitPrice':'12000','lineTotal':'12000',
              'normalizedBaseQuantity':'1.000000','trace':[],
              'priceSignature':'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb',
            }],
            'subtotal':'12000','discountTotal':'0','taxTotal':'0',
            'grandTotal':'12000',
          }}),200);
        }
        if(request.url.path=='/v1/catalog/price-lists'){
          return http.Response(jsonEncode({'items':[
            {'id':priceList,'code':'SELL','name':'Giá bán','active':true}]}),200);
        }
        if(request.url.path=='/v1/sales/orders'&&request.method=='GET'){
          return http.Response(jsonEncode({'items':created?[
            {'id':order,'documentNo':null,'customerName':'Khách hàng A',
              'total':'12000','status':'DRAFT','versionStatus':'DRAFT','revision':0},
          ]:[]}),200);
        }
        if(request.url.path=='/v1/sales/orders'&&request.method=='POST'){
          postedKey=request.headers['idempotency-key'];
          posted=jsonDecode(request.body) as Map<String,dynamic>;
          createRequests++;
          observedKeys.add(postedKey);
          observedBodies.add(request.body);
          created=true;
          if(createRequests==1)throw http.ClientException('ACK lost after COMMIT');
          if(createRequests==3)return http.Response(jsonEncode({
            'error':{'code':'PRICE_UNAVAILABLE_OR_PRODUCT_INACTIVE'}}),409);
          return http.Response(jsonEncode({
            'id':order,'status':'DRAFT','versionStatus':'DRAFT',
            'revision':0,'total':'12000'}),201);
        }
        return http.Response(jsonEncode({'error':{'code':'NOT_FOUND'}}),404);
      }));
    addTearDown(client.dispose);
    tester.view.devicePixelRatio=1;
    tester.view.physicalSize=const Size(1280,900);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(MaterialApp(theme:erpTheme(touch:false),
      home:Scaffold(body:CompanyWorkspace(previewOnly:false,
        grants:rights,session:loggedIn(),client:client))));
    await tester.ensureVisible(find.byKey(const ValueKey('company-CompanyGroup.sales')));
    await tester.tap(find.byKey(const ValueKey('company-CompanyGroup.sales')));
    await tester.pumpAndSettle();
    await tester.runAsync(() async => Future<void>.delayed(const Duration(milliseconds:120)));
    await tester.pumpAndSettle();
    expect(calls,contains('/v1/catalog/branches'));
    expect(calls,contains('/v1/sales/orders'));
    expect(find.text('Chưa có đơn hàng.'),findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('sales-create')));
    await tester.pumpAndSettle();
    await tester.runAsync(() async => Future<void>.delayed(const Duration(milliseconds:120)));
    await tester.pumpAndSettle();
    expect(find.text('Lập đơn bán hàng'),findsWidgets);
    await tester.enterText(find.byKey(const ValueKey('sales-sku-search')),'P01');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    await tester.runAsync(() async=>
      Future<void>.delayed(const Duration(milliseconds:120)));
    await tester.pumpAndSettle();
    // Price must arrive automatically after selecting SKU; no Tra giá click.
    await tester.pump(const Duration(milliseconds:400));
    await tester.runAsync(() async =>
      Future<void>.delayed(const Duration(milliseconds:120)));
    await tester.pumpAndSettle();
    expect(calls,contains('/v1/sales/quote'));
    final save= tester.widget<FilledButton>(
      find.byKey(const ValueKey('sales-save')));
    expect(save.onPressed,isNotNull);
    await tester.tap(find.byKey(const ValueKey('sales-save')));
    await tester.pumpAndSettle();
    await tester.runAsync(() async => Future<void>.delayed(const Duration(milliseconds:120)));
    await tester.pumpAndSettle();
    expect(createRequests,1);
    expect(find.text('Kiểm tra đơn vừa lưu'),findsOneWidget);
    // The next tap replays the same JSON and key; it must not open a new form.
    await tester.tap(find.byKey(const ValueKey('sales-create')));
    await tester.pumpAndSettle();
    await tester.runAsync(() async =>
      Future<void>.delayed(const Duration(milliseconds:120)));
    await tester.pumpAndSettle();
    expect(createRequests,2);
    expect(observedKeys[0],isNotNull);
    expect(observedKeys[1],observedKeys[0]);
    expect(observedBodies[1],observedBodies[0]);
    expect(postedKey,isNotNull);
    expect(posted!['branchId'],branch);
    expect((posted!['lines'] as List).single['quantity'],'1');
    expect((posted!['lines'] as List).single['sellSkuId'],sellSku);
    expect(calls,contains('/v1/sales/quote'));
    expect(find.text('Đang lập'),findsOneWidget);

    // A definitive price validation error is not an ambiguous lost ACK.
    // The form must be reopened with a new key rather than retrying forever.
    await tester.tap(find.byKey(const ValueKey('sales-create')));
    await tester.pumpAndSettle();
    await tester.runAsync(() async =>
      Future<void>.delayed(const Duration(milliseconds:120)));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('sales-sku-search')),'P01');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    await tester.runAsync(() async=>
      Future<void>.delayed(const Duration(milliseconds:120)));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('sales-quote')));
    await tester.pumpAndSettle();
    await tester.runAsync(() async =>
      Future<void>.delayed(const Duration(milliseconds:120)));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('sales-save')));
    await tester.pumpAndSettle();
    await tester.runAsync(() async =>
      Future<void>.delayed(const Duration(milliseconds:120)));
    await tester.pumpAndSettle();
    expect(createRequests,3);
    expect(find.text('Kiểm tra đơn vừa lưu'),findsNothing);
    expect(find.byKey(const ValueKey('sales-create')),findsOneWidget);
    // After definite rejection the user can compose a new order.
    await tester.tap(find.byKey(const ValueKey('sales-create')));
    await tester.pumpAndSettle();
    await tester.runAsync(() async =>
      Future<void>.delayed(const Duration(milliseconds:120)));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('sales-save')),findsOneWidget);
    await tester.tap(find.text('Đóng').last);
    await tester.pumpAndSettle();
    expect(find.textContaining('nháp',findRichText:true),findsNothing);
    expect(find.textContaining('DEV',findRichText:true),findsNothing);
    // Allow the upper-right success notification to expire before disposing the test tree.
    await tester.pump(const Duration(seconds:5));
  });
  testWidgets('R2: scan barcode, quote and recover lost confirm ACK without double posting', (tester)async{
    var saved=false,confirmed=false,confirmCount=0,quoteCount=0,skuSearchCount=0;
    var useLongQuotedPrice=false;
    var stockRequests=0;
    const warehouse='00000000-0000-4000-8000-000000000009';
    const precedingSku='00000000-0000-4000-8000-00000000000a';
    final traces=<String>[];
    final skuQuoteQuantities=<String>[];
    http.Response reply(Object data,int status)=>http.Response(jsonEncode(data),status,
      headers:const {'content-type':'application/json; charset=utf-8'});
    final grants=[...rights,
      IdentityGrant(roleId:'confirm',permission:'orders.confirm',branchId:branch),
      IdentityGrant(roleId:'stock',permission:'inventory.read',
        branchId:branch,warehouseId:warehouse)];
    final session=IdentitySession(actorId:user,token:'local-r2-session',
      expiresAt:DateTime.now().add(const Duration(hours:1)),grants:grants);
    final client=ErpIdentityClient(apiOrigin:'https://erp.example.test',
      httpClient:MockClient((request)async{
        final path=request.url.path;
        traces.add(request.method+' '+path);
        if(path=='/v1/sales/entry-settings')return reply({'settings':{'deliveryChoice':'PICKUP'}},200);
        if(path=='/v1/auth/config'){
          return reply({'enabled':true},200);
        }
        if(path=='/v1/catalog/branches'){
          return reply({'items':[{'id':branch,'code':'MAIN',
            'name':'Chi nhánh chính'}]},200);
        }
        if(path=='/v1/catalog/customers'){
          return reply({'items':[{'id':customer,'code':'KH01',
            'name':'Khách A','active':true,'deliveryAddress':'Địa chỉ A'}]},200);
        }
        if(path=='/v1/catalog/r1/skus'){
          final term=request.url.queryParameters['q'];
          if(term!=null)skuSearchCount++;
          final ambiguous=term=='BARCODE-A1'
            ?<Map<String,dynamic>>[{'id':precedingSku,
              'productId':'00000000-0000-4000-8000-00000000000b',
              'code':'SKU-00','productName':'BARCODE-A1 tương tự',
              'barcode':'OTHER','unitCode':'cái','active':true}]
            :<Map<String,dynamic>>[];
          return reply({'items':[...ambiguous,{'id':sellSku,
            'productId':product,'code':'SKU-01','productName':'Sản phẩm A',
            'barcode':'BARCODE-A1','unitCode':'thùng','active':true}]},200);
        }
        if(path=='/v1/catalog/warehouses'){
          return reply({'items':[{'id':warehouse,'code':'MAIN',
            'name':'Kho chính','branchId':branch}]},200);
        }
        if(path=='/v1/inventory/balances'){
          expect(request.url.queryParameters['warehouseId'],warehouse);
          stockRequests++;
          if(stockRequests==1){
            return reply({'error':{'code':'INVENTORY_TEMPORARY',
              'message':'Kho tạm thời không phản hồi'}},503);
          }
          return reply({'items':[{'productId':product,'available':'8',
            'baseUnit':'cái'}],'hasMore':false},200);
        }
        if(path=='/v1/catalog/r1/resolve'){
          final body=jsonDecode(request.body) as Map<String,dynamic>;
          if(body['sellSkuId']==precedingSku){
            return reply({'quote':{'unitPrice':'12000','priceSignature':'other'}},200);
          }
          expect(body['sellSkuId'],sellSku);
          expect(body['customerId'],customer);
          expect(body['priceListId'],priceList);
          skuQuoteQuantities.add(body['quantity'].toString());
          final amount=body['quantity']=='2'?'45000':'35000';
          return reply({'quote':{'unitPrice':amount,'priceSignature':'source'}},200);
        }
        if(path=='/v1/catalog/price-lists'){
          return reply({'items':[{'id':priceList,
            'code':'SELL','name':'Bảng giá bán','active':true}]},200);
        }
        if(path=='/v1/catalog/r1/channels'){
          return reply({'items':[]},200);
        }
        if(path=='/v1/sales/orders'&&request.method=='GET'){
          return reply({'items':saved?[{
            'id':order,'documentNo':confirmed?'SO-20261121-000001':null,
            'status':confirmed?'CONFIRMED':'DRAFT',
            'versionStatus':confirmed?'CONFIRMED':'DRAFT',
            'customerName':'Khách A','total':'35000',
            'revision':confirmed?1:0,
            'fulfillmentStatus':'NOT_ALLOCATED','deliveryStatus':'NOT_DISPATCHED',
            'paymentStatus':'NOT_DUE',
          }]:[]},200);
        }
        if(path=='/v1/sales/quote'){
          quoteCount++;
          final body=jsonDecode(request.body) as Map<String,dynamic>;
          expect(body['branchId'],branch);
          expect((body['lines'] as List).single['sellSkuId'],sellSku);
          final amount=useLongQuotedPrice?'123456789012345':'35000';
          return reply({'quote':{
            'lines':[{'sellSkuId':sellSku,'unitPrice':amount,'lineTotal':amount,
              'normalizedBaseQuantity':'1.000000',
              'trace':[{'scope':'BASE_RULE'}],
              'priceSignature':'cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc'}],
            'subtotal':amount,'discountTotal':'0','taxTotal':'0',
            'grandTotal':amount,
          }},200);
        }
        if(path=='/v1/sales/orders'&&request.method=='POST'){
          final body=jsonDecode(request.body) as Map<String,dynamic>;
          expect((body['lines'] as List).single['sellSkuId'],sellSku);
          expect(body.containsKey('_confirmAfterSave'),false);
          saved=true;
          return reply({'id':order,'branchId':branch,
            'status':'DRAFT','revision':0,'total':'35000'},201);
        }
        if(path=='/v1/sales/orders/$order'&&request.method=='GET'){
          return reply({'order':{
            'id':order,'branchId':branch,'revision':confirmed?1:0,
            'versionStatus':confirmed?'CONFIRMED':'DRAFT',
            'status':confirmed?'CONFIRMED':'DRAFT',
            'total':'35000','lines':[],'history':[],
          }},200);
        }
        if(path=='/v1/sales/orders/$order/confirm'){
          confirmCount++;
          expect(request.headers['if-match'],'0');
          confirmed=true;
          throw http.ClientException('Confirmation ACK lost after COMMIT');
        }
        return reply({'error':{'code':'NOT_FOUND'}},404);
      }));
    addTearDown(client.dispose);
    tester.view.devicePixelRatio=1;
    tester.view.physicalSize=const Size(1366,768);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(MaterialApp(theme:erpTheme(touch:false),
      home:Scaffold(body:CompanyWorkspace(previewOnly:false,
        grants:grants,session:session,client:client))));
    await tester.ensureVisible(find.byKey(const ValueKey('company-CompanyGroup.sales')));
    await tester.tap(find.byKey(const ValueKey('company-CompanyGroup.sales')));
    await tester.pumpAndSettle();
    await tester.runAsync(() async=>Future<void>.delayed(const Duration(milliseconds:120)));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('sales-create')));
    await tester.pumpAndSettle();
    await tester.runAsync(() async=>
      Future<void>.delayed(const Duration(milliseconds:120)));
    await tester.pumpAndSettle();
    expect(tester.takeException(),isNull,reason:'Composer render error: $traces');
    expect(find.byKey(const ValueKey('sales-sku-search')),findsOneWidget,
      reason:'Actual calls: $traces; visible text: ${tester.widgetList<Text>(find.byType(Text)).map((t)=>t.data).take(30).toList()}');
    expect(find.byKey(const ValueKey('sales-save-confirm')),findsOneWidget);
    final contextSize=tester.getSize(find.byKey(const ValueKey('sales-order-context')));
    expect(contextSize.height,lessThan(90),reason:'Warehouse, price list and channel must share one desktop row');
    expect(find.text('Người mua và chính sách giá'),findsNothing);
    // Fast-sale shortcuts navigate without closing the composer.
    await tester.sendKeyEvent(LogicalKeyboardKey.f3);
    await tester.pump();
    expect(tester.widget<TextField>(find.byKey(const ValueKey('sales-sku-search')))
      .focusNode?.hasFocus,isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.f4);
    await tester.pump();
    expect(tester.widget<TextField>(find.byKey(const ValueKey('sales-customer-search')))
      .focusNode?.hasFocus,isTrue);
    // Results show R1-C resolved prices and stock from an explicitly scoped warehouse.
    await tester.enterText(find.byKey(const ValueKey('sales-sku-search')),'Sản phẩm');
    await tester.pump(const Duration(milliseconds:250));
    await tester.runAsync(() async=>
      Future<void>.delayed(const Duration(milliseconds:120)));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('sales-sku-dropdown')),findsOneWidget);
    expect(tester.getSize(find.byKey(const ValueKey('sales-sku-dropdown'))).height,lessThan(180));
    expect(tester.getSize(find.byKey(const ValueKey('sales-sku-search'))).width,lessThanOrEqualTo(760));
    expect(find.text('35,000 ₫'),findsWidgets);
    expect(find.text('Chưa xác định tồn'),findsWidgets,
      reason:'Transient inventory failure must not fabricate stock');
    await tester.tap(find.byTooltip('Tìm hàng'));
    await tester.runAsync(() async=>
      Future<void>.delayed(const Duration(milliseconds:120)));
    await tester.pumpAndSettle();
    expect(stockRequests,2,reason:'Search again must retry scoped inventory after 503');
    expect(find.text('8 cái'),findsOneWidget);
    expect(find.textContaining('SKU SKU-01'),findsWidgets);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('sales-sku-dropdown')),findsNothing);
    // Wait until the substring match is cached ahead of the exact barcode.
    // Enter must still pick SKU-01, not the initially highlighted SKU-00.
    await tester.enterText(find.byKey(const ValueKey('sales-sku-search')),'BARCODE-A1');
    await tester.pump(const Duration(milliseconds:280));
    await tester.runAsync(() async=>
      Future<void>.delayed(const Duration(milliseconds:120)));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('sales-sku-result-0')),findsOneWidget);
    expect(find.textContaining('SKU SKU-00'),findsWidgets);
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    await tester.runAsync(() async=>Future<void>.delayed(const Duration(milliseconds:120)));
    await tester.pumpAndSettle();
    expect(skuSearchCount,greaterThanOrEqualTo(1));
    expect(find.byKey(const ValueKey('sales-line-0')),findsOneWidget);
    expect(find.textContaining('SKU SKU-01'),findsWidgets,
      reason:'Exact barcode match must beat the first substring result');
    expect(find.textContaining('SKU SKU-00'),findsNothing);
    expect(tester.widget<TextField>(find.byKey(const ValueKey('sales-qty-0')))
      .focusNode?.hasFocus,isTrue,reason:'Selecting a SKU must focus its quantity');
    // Set a tiered quantity first, then open the picker and remove that line.
    await tester.enterText(find.byKey(const ValueKey('sales-qty-0')),'2');
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const ValueKey('sales-sku-search')));
    await tester.enterText(find.byKey(const ValueKey('sales-sku-search')),'SKU-01');
    await tester.pump(const Duration(milliseconds:280));
    await tester.runAsync(() async=>
      Future<void>.delayed(const Duration(milliseconds:120)));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('sales-sku-dropdown')),findsOneWidget);
    expect(skuQuoteQuantities,contains('2'),
      reason:'R1-C must receive the edited selling quantity');
    await tester.ensureVisible(find.byKey(const ValueKey('sales-sku-dropdown')));
    await tester.pumpAndSettle();
    expect(find.text('45,000 ₫'),findsWidgets,
      reason:'Server quotes $skuQuoteQuantities; visible: ${tester.widgetList<Text>(find.byType(Text)).map((t)=>t.data).whereType<String>().where((t)=>t.contains('giá')||t.contains('₫')).toList()}');
    await tester.ensureVisible(find.byKey(const ValueKey('sales-remove-0')));
    await tester.tap(find.byKey(const ValueKey('sales-remove-0')));
    await tester.runAsync(() async=>
      Future<void>.delayed(const Duration(milliseconds:120)));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const ValueKey('sales-sku-dropdown')));
    await tester.pumpAndSettle();
    expect(find.text('35,000 ₫'),findsWidgets,
      reason:'Removed quantity tier must not remain in picker; $skuQuoteQuantities');
    await tester.ensureVisible(find.byKey(const ValueKey('sales-sku-result-0')));
    await tester.tap(find.byKey(const ValueKey('sales-sku-result-0')));
    await tester.pumpAndSettle();
    // Escape cannot silently discard a composed sale.
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('Bỏ thay đổi đơn hàng?'),findsOneWidget);
    await tester.tap(find.text('Tiếp tục nhập'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('sales-line-0')),findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('sales-quote')));
    await tester.pumpAndSettle();
    await tester.runAsync(() async=>Future<void>.delayed(const Duration(milliseconds:120)));
    await tester.pumpAndSettle();
    // Automatic server quotes now run whenever the SKU/quantity changes;
    // manual refresh must not be required to reach a usable price.
    expect(quoteCount,greaterThanOrEqualTo(1));
    expect(find.textContaining('35,000 ₫'),findsWidgets);
    // Large server amounts and a carton unit must fit a 320px viewport.
    useLongQuotedPrice=true;
    final countBeforeManualRefresh=quoteCount;
    await tester.tap(find.byKey(const ValueKey('sales-quote')));
    await tester.pumpAndSettle();
    await tester.runAsync(() async=>
      Future<void>.delayed(const Duration(milliseconds:120)));
    await tester.pumpAndSettle();
    expect(quoteCount,countBeforeManualRefresh+1);
    for(final viewport in const [Size(1440,900),Size(1280,800),
      Size(390,844),Size(360,740),Size(320,700)]){
      tester.view.physicalSize=viewport;
      await tester.pumpAndSettle();
      expect(tester.takeException(),isNull,
        reason:'R2 order workspace must remain usable at $viewport');
      expect(find.byKey(const ValueKey('sales-quote')),findsOneWidget);
      expect(find.byKey(const ValueKey('sales-save-confirm')),findsOneWidget);
      expect(find.byKey(const ValueKey('sales-line-0')),findsOneWidget);
    }
    tester.view.physicalSize=const Size(1366,768);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('sales-save-confirm')));
    await tester.pumpAndSettle();
    await tester.runAsync(() async=>Future<void>.delayed(const Duration(milliseconds:150)));
    await tester.pumpAndSettle();
    expect(confirmCount,1);
    expect(find.text('Kiểm tra xác nhận'),findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('sales-create')));
    await tester.pumpAndSettle();
    await tester.runAsync(() async=>Future<void>.delayed(const Duration(milliseconds:120)));
    await tester.pumpAndSettle();
    expect(confirmCount,1,reason:'Read-before-retry must not confirm a second time');
    expect(find.text('Kiểm tra xác nhận'),findsNothing);
    await tester.pump(const Duration(seconds:5));
  });


  testWidgets('Bulk header selects confirmed and in-amendment orders together',
      (tester)async{
    const editing='00000000-0000-4000-8000-000000000008';
    var writes=0;
    final client=ErpIdentityClient(apiOrigin:'https://erp.example.test',
      httpClient:MockClient((request)async{
        if(request.method!='GET')writes++;
        http.Response ok(Map<String,dynamic> data)=>http.Response(jsonEncode(data),200,
          headers:const {'content-type':'application/json; charset=utf-8'});
        if(request.url.path=='/v1/catalog/branches'){
          return ok({'items':[{'id':branch,'name':'Chi nhánh chính'}]});
        }
        if(request.url.path=='/v1/sales/orders'){
          return ok({'items':[
            {'id':order,'documentNo':'SO-20261128-000002',
              'customerName':'Khách A','total':'66640',
              'status':'CONFIRMED','versionStatus':'CONFIRMED',
              'deliveryChoice':'MANUAL','fulfillmentStatus':'NOT_ALLOCATED',
              'deliveryStatus':'NOT_DISPATCHED','paymentStatus':'NOT_DUE'},
            {'id':editing,'documentNo':'SO-20261124-000001',
              'customerName':'Khách B','total':'9800',
              'status':'CONFIRMED','versionStatus':'DRAFT',
              'deliveryChoice':'MANUAL','fulfillmentStatus':'NOT_ALLOCATED',
              'deliveryStatus':'NOT_DISPATCHED','paymentStatus':'NOT_DUE'},
          ]});
        }
        return http.Response('{}',404);
      }));
    addTearDown(client.dispose);
    tester.view.devicePixelRatio=1;
    tester.view.physicalSize=const Size(1440,1000);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(MaterialApp(theme:erpTheme(touch:false),
      home:Scaffold(body:SalesWorkspace(client:client,session:loggedIn()))));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('sales-orders-bulk-tab')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('sales-bulk-row-$order')),findsOneWidget);
    expect(find.byKey(const ValueKey('sales-bulk-row-$editing')),findsOneWidget);
    expect(find.byKey(const ValueKey('sales-bulk-header-select-all')),findsOneWidget);
    expect(tester.widget<Checkbox>(
      find.byKey(const ValueKey('sales-bulk-row-$editing'))).onChanged,isNotNull,
      reason:'Amending order must still be selectable, not silently disabled');
    await tester.tap(find.byKey(const ValueKey('sales-bulk-select-all')));
    await tester.pumpAndSettle();
    expect(tester.widget<Checkbox>(
      find.byKey(const ValueKey('sales-bulk-row-$order'))).value,isTrue);
    expect(tester.widget<Checkbox>(
      find.byKey(const ValueKey('sales-bulk-row-$editing'))).value,isTrue);
    expect(find.text('Đã chọn 2 đơn'),findsOneWidget);
    expect(find.textContaining('1 đơn đã xác nhận trong danh sách đã tải'),findsOneWidget);
    expect(writes,0,reason:'Selection cannot post stock, deliveries or money');
    await tester.ensureVisible(find.byKey(
      const ValueKey('sales-bulk-header-select-all')));
    await tester.tap(find.byKey(const ValueKey('sales-bulk-header-select-all')));
    await tester.pumpAndSettle();
    expect(tester.widget<Checkbox>(
      find.byKey(const ValueKey('sales-bulk-row-$order'))).value,isFalse);
    expect(tester.widget<Checkbox>(
      find.byKey(const ValueKey('sales-bulk-row-$editing'))).value,isFalse);
  });

}
