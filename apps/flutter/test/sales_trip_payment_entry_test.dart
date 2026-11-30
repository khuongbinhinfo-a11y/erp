import 'dart:convert';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:erp_distribution/ui/identity_client.dart';
import 'package:erp_distribution/ui/sales_workspace.dart';
import 'package:erp_distribution/ui/trip_execution_panel.dart';
import 'package:erp_distribution/ui/erp_tokens.dart';

void main(){
 for(final desktop in [true,false]){
  testWidgets('branch-only finance opens trip settlement from ${desktop?"split":"full"} order detail',(tester)async{
   const b='11111111-1111-4111-8111-111111111111';
   const w='22222222-2222-4222-8222-222222222222';
   const t='33333333-3333-4333-8333-333333333333';
   const id='44444444-4444-4444-8444-444444444444';
   var contexts=0,reads=0,writes=0;
   final order=<String,dynamic>{'id':id,'documentNo':'SO-TRIP-1',
    'customerName':'Customer','total':'2000','subtotal':'2000','discountTotal':'0','taxTotal':'0',
    'status':'CONFIRMED','versionStatus':'CONFIRMED','revision':9,
    'deliveryChoice':'TRIP','fulfillmentStatus':'FULFILLED','deliveryStatus':'DELIVERED',
    'paymentStatus':'PARTIALLY_PAID','shipping':{'deliveryChoice':'TRIP',
     'warehouseId':w,'warehouseName':'Warehouse'},'lines':[],'history':[]};
   final client=ErpIdentityClient(apiOrigin:'https://erp.example.test',
    httpClient:MockClient((request)async{
     http.Response reply(Map<String,dynamic> data)=>http.Response(jsonEncode(data),200,
      headers:const {'content-type':'application/json; charset=utf-8'});
     if(request.method!='GET')writes++;
     switch(request.url.path){
      case '/v1/catalog/branches':return reply({'items':[{'id':b,'name':'Branch'}]});
      case '/v1/sales/orders':return reply({'items':[order]});
      case '/v1/sales/orders/$id':return reply({'order':order});
      case '/v1/delivery/execution/settlement':
       contexts++;expect(request.url.queryParameters['branchId'],b);
       expect(request.url.queryParameters['orderId'],id);
       return reply({'context':{'branchId':b,'warehouseId':w,'tripId':t}});
      case '/v1/delivery/execution/read':
       reads++;expect(request.url.queryParameters['tripId'],t);
       return reply({'execution':{'tripId':t,'tripNo':'TG-1','status':'COMPLETED',
        'financialOnly':true,'revision':3,'assignedDriver':false,'collections':[],
        'stops':[{'orderId':id,'sequenceNo':1,'revision':9,'documentNo':'SO-TRIP-1',
         'customerName':'Customer','deliveryAddress':'','remaining':'2000','lines':[],'attempts':[]}]}});
     }
     return http.Response('{}',404);
    }));
   addTearDown(client.dispose);
   tester.view.devicePixelRatio=1;
   tester.view.physicalSize=desktop?const Size(1440,1000):const Size(650,1200);
   addTearDown(tester.view.resetPhysicalSize);addTearDown(tester.view.resetDevicePixelRatio);
   final session=IdentitySession(actorId:'finance',token:'token',installationId:'install',
    expiresAt:DateTime.now().add(const Duration(hours:1)),grants:const [
     IdentityGrant(roleId:'f',permission:'orders.read',branchId:b),
     IdentityGrant(roleId:'f',permission:'finance.payments.record',branchId:b)]);
   await tester.pumpWidget(MaterialApp(theme:erpTheme(touch:!desktop),home:Scaffold(
    body:SalesWorkspace(client:client,session:session))));
   await tester.pumpAndSettle();
   if(desktop){await tester.tap(find.byKey(const ValueKey('sales-order-row-$id')));}
   else{await tester.tap(find.text('SO-TRIP-1'));}
   await tester.pumpAndSettle();
   final action=find.byKey(const ValueKey('trip-office-payment-$id'));
   expect(action,findsOneWidget);
   await tester.ensureVisible(action);await tester.tap(action);await tester.pumpAndSettle();
   expect(find.byType(TripExecutionPanel),findsOneWidget);
   expect(contexts,1);expect(reads,1);expect(writes,0);
   expect(tester.takeException(),isNull);
  });
 }
}
