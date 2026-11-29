import 'dart:convert';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:erp_distribution/ui/identity_client.dart';
import 'package:erp_distribution/ui/trip_execution_panel.dart';
import 'package:erp_distribution/ui/erp_tokens.dart';
import 'package:erp_distribution/local/local_driver.dart';
import 'package:erp_distribution/local/local_store.dart';

const b='11111111-1111-4111-8111-111111111111';
const w='22222222-2222-4222-8222-222222222222';
const t='33333333-3333-4333-8333-333333333333';
const o='44444444-4444-4444-8444-444444444444';
const d='55555555-5555-4555-8555-555555555555';

class _MemoryDriver implements AtomicLocalDriver{
 final rows=<String,String>{};
 @override Future<String?> read(String key)async=>rows[key];
 @override Future<bool> compareAndSwap(String key,String? expected,String? next)async{
  if(rows[key]!=expected)return false;
  if(next==null)rows.remove(key);else rows[key]=next;
  return true;
 }
 @override Future<void> write(String key,String value)async{rows[key]=value;}
 @override Future<void> remove(String key)async{rows.remove(key);}
}

void main(){
 testWidgets('T5-D mobile detail is read-only, and cancelled execution sheets never post',
 (tester)async{
  var writes=0,reads=0;
  var isAssignedDriver=true;
  final client=ErpIdentityClient(apiOrigin:'https://erp.example.test',
   httpClient:MockClient((req)async{
    if(req.method!='GET')writes++;
    if(req.headers['authorization']!='Bearer test-token'){
     return http.Response('{}',401);
    }
    if(req.url.path!='/v1/delivery/execution/read'){
     return http.Response('{}',404);
    }
    reads++;
    return http.Response(jsonEncode({'execution':{
     'tripId':t,'tripNo':'TG-20261128-000001','status':'DEPARTED','revision':3,
     'driverId':'66666666-6666-4666-8666-666666666666',
     'assignedDriver':isAssignedDriver,
     'collections':[],
     'stops':[{
      'orderId':o,'revision':5,'sequenceNo':1,'customerName':'Khách giao',
      'documentNo':'SO-20261128-000001','deliveryAddress':'Đường A',
      'due':'2000','paid':'0','remaining':'2000',
      'attempts':[],
      'lines':[{
       'dispatchId':d,'sourceLine':1,'productName':'Sản phẩm A',
       'baseUnit':'cai','issuedBase':'4.000000','deliveredBase':'2.000000',
       'returnedBase':'0.000000','onVehicleBase':'2.000000'
      }]
     }]
    }}),200,headers:const {'content-type':'application/json'});
   }));
  addTearDown(client.dispose);
  final session=IdentitySession(actorId:'driver',token:'test-token',
   expiresAt:DateTime.now().add(const Duration(hours:2)),grants:[
    IdentityGrant(roleId:'d',permission:'delivery.execute',branchId:b),
    IdentityGrant(roleId:'m',permission:'delivery.update',branchId:b),
    IdentityGrant(roleId:'h',permission:'delivery.cod.handover',branchId:b),
    IdentityGrant(roleId:'p',permission:'finance.payments.record',branchId:b),
    IdentityGrant(roleId:'r',permission:'inventory.read',branchId:b,warehouseId:w),
    IdentityGrant(roleId:'i',permission:'inventory.post',branchId:b,warehouseId:w),
   ]);
  tester.view.physicalSize=const Size(420,900);
  tester.view.devicePixelRatio=1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(MaterialApp(theme:erpTheme(touch:true),
   home:Scaffold(body:SingleChildScrollView(child:TripExecutionPanel(
    client:client,session:session,branchId:b,warehouseId:w,tripId:t)))));
  await tester.pumpAndSettle();
  expect(reads,1);
  expect(writes,0);
  await tester.tap(find.byKey(const ValueKey('exec-stop-$o')));
  await tester.pumpAndSettle();
  for(final action in ['Xác nhận giao','Nhập trả','Thu COD']){
   await tester.tap(find.text(action).first);
   await tester.pumpAndSettle();
   if(action!='Xác nhận giao')expect(find.byType(TextFormField),findsWidgets);
   else expect(find.textContaining('Kết quả giao'),findsWidgets);
   await tester.tapAt(const Offset(8,8)); // dismiss modal barrier, no POST
   await tester.pumpAndSettle();
   expect(tester.takeException(),isNull,reason:'No disposed controller during reverse animation');
   expect(writes,0,reason:'Cancelled action cannot create a server mutation');
  }
  // Dispatcher/owner can have delivery.execute without being assigned driver.
  // A refreshed trip must not offer driver-only attempt or COD controls.
  isAssignedDriver=false;
  await tester.tap(find.text('Đối chiếu'));
  await tester.pumpAndSettle();
  expect(reads,2);
  // Refresh remounts the tile collapsed: reopen before verifying hidden actions.
  await tester.tap(find.byKey(const ValueKey('exec-stop-$o')));
  await tester.pumpAndSettle();
  expect(find.text('Xác nhận giao'),findsNothing);
  expect(find.text('Thu COD'),findsNothing);
  expect(find.text('Nhập trả'),findsOneWidget);
  expect(writes,0);
 });

 testWidgets('T5-D saved reschedule offers an explicit exact-key retry action',
 (tester)async{
  var recoveryReads=0,posts=0;
  String? keySeen,timeSeen,revisionSeen;
  final store=ErpLocalStore(_MemoryDriver());
  const originalTime='2026-12-03T11:00:00.000Z';
  const originalKey='saved-original-key';
  final original=<String,dynamic>{
   'branchId':b,'warehouseId':w,'tripId':t,'orderId':o,
   'result':'RESCHEDULED','reasonCode':'CUSTOMER_ABSENT',
   'rescheduledFor':originalTime,
   'lines':[{'dispatchId':d,'sourceLine':1,'deliveredBase':'0'}],
  };
  const scope=LocalScope(origin:'https://erp.example.test',
   installation:'install-test',actor:'driver',branch:b,warehouse:w);
  await store.saveDeliveryPending(scope,t,{
   'key':originalKey,'action':'attempt','revision':7,'body':original});
  final client=ErpIdentityClient(apiOrigin:'https://erp.example.test',
   localStore:store,httpClient:MockClient((req)async{
    if(req.method=='GET'&&req.url.path=='/v1/delivery/execution/read'){
     return http.Response(jsonEncode({'execution':{
      'tripId':t,'tripNo':'TG-001','revision':3,'status':'DEPARTED',
      'driverId':d,'assignedDriver':true,'collections':[],'stops':[],
     }}),200,headers:const {'content-type':'application/json'});
    }
    if(req.method=='POST'&&req.url.path=='/v1/delivery/execution/recovery'){
     recoveryReads++;
     return http.Response('{"receipt":null}',200,
      headers:const {'content-type':'application/json'});
    }
    if(req.method=='POST'&&req.url.path=='/v1/delivery/execution/attempt'){
     posts++;
     keySeen=req.headers['idempotency-key'];
     revisionSeen=req.headers['if-match'];
     timeSeen=(jsonDecode(req.body) as Map)['rescheduledFor'] as String?;
     return http.Response('{"id":"reschedule-confirmed"}',201,
      headers:const {'content-type':'application/json'});
    }
    return http.Response('{}',404);
   }));
  addTearDown(client.dispose);
  final session=IdentitySession(actorId:'driver',token:'test-token',
   installationId:'install-test',
   expiresAt:DateTime.now().add(const Duration(hours:2)),grants:[
    IdentityGrant(roleId:'d',permission:'delivery.execute',branchId:b),
    IdentityGrant(roleId:'r',permission:'inventory.read',branchId:b,warehouseId:w),
   ]);
  tester.view.physicalSize=const Size(420,900);
  tester.view.devicePixelRatio=1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(MaterialApp(theme:erpTheme(touch:true),
   home:Scaffold(body:SingleChildScrollView(child:TripExecutionPanel(
    client:client,session:session,branchId:b,warehouseId:w,tripId:t)))));
  await tester.pumpAndSettle();
  expect(find.byKey(const ValueKey('trip-execution-retry-pending')),findsOneWidget);
  expect(posts,0);
  await tester.tap(find.byKey(const ValueKey('trip-execution-retry-pending')));
  await tester.pumpAndSettle();
  expect(recoveryReads,1);
  expect(posts,1);
  expect(keySeen,originalKey);
  expect(revisionSeen,'7');
  expect(timeSeen,originalTime);
  expect(await store.deliveryPending(scope,t),isNull);
  expect(find.byKey(const ValueKey('trip-execution-retry-pending')),findsNothing);
 });

 test('T5-D reschedule formatter strips microseconds but keeps UTC milliseconds',(){
  final exact=DateTime.utc(2026,11,30,10,20,30,123,456);
  expect(formatTripRescheduleTimestamp(exact),'2026-11-30T10:20:30.123Z');
  expect(formatTripRescheduleTimestamp(DateTime.utc(2026,11,30,10,20,30)),
   '2026-11-30T10:20:30.000Z');
 });

 testWidgets('T5-D choosing default next-day reschedule posts a valid 3-digit UTC time',
 (tester)async{
  var posts=0;
  String? sentTime;
  final client=ErpIdentityClient(apiOrigin:'https://erp.example.test',
   localStore:ErpLocalStore(_MemoryDriver()),httpClient:MockClient((req)async{
    if(req.method=='GET'&&req.url.path=='/v1/delivery/execution/read'){
     return http.Response(jsonEncode({'execution':{
      'tripId':t,'tripNo':'TG-001','status':'DEPARTED','revision':3,
      'driverId':d,'assignedDriver':true,'collections':[],
      'stops':[{
       'orderId':o,'revision':5,'sequenceNo':1,
       'customerName':'Khách A','documentNo':'SO-001',
       'deliveryAddress':'Đường A','remaining':'1000',
       'attempts':[],
       'lines':[{'dispatchId':d,'sourceLine':1,'productName':'Hàng A',
        'baseUnit':'cai','issuedBase':'1.000000','deliveredBase':'0.000000',
        'returnedBase':'0.000000','onVehicleBase':'1.000000'}],
      }],
     }}),200,headers:const {'content-type':'application/json'});
    }
    if(req.method=='POST'&&req.url.path=='/v1/delivery/execution/attempt'){
     posts++;
     final payload=Map<String,dynamic>.from(jsonDecode(req.body) as Map);
     sentTime=payload['rescheduledFor'] as String?;
     if(sentTime==null||!RegExp(r'\.[0-9]{3}Z$').hasMatch(sentTime!)){
      return http.Response('{"error":{"code":"DELIVERY_ATTEMPT_TIME_INVALID"}}',400,
       headers:const {'content-type':'application/json'});
     }
     return http.Response('{"id":"ack"}',201,
      headers:const {'content-type':'application/json'});
    }
    if(req.method=='POST'&&req.url.path=='/v1/delivery/execution/recovery'){
     return http.Response('{"receipt":null}',200,
      headers:const {'content-type':'application/json'});
    }
    return http.Response('{}',404);
   }));
  addTearDown(client.dispose);
  final session=IdentitySession(actorId:'driver',token:'test-token',
   installationId:'install-test',
   expiresAt:DateTime.now().add(const Duration(hours:2)),grants:[
    IdentityGrant(roleId:'d',permission:'delivery.execute',branchId:b),
    IdentityGrant(roleId:'r',permission:'inventory.read',branchId:b,warehouseId:w),
   ]);
  tester.view.physicalSize=const Size(420,900);
  tester.view.devicePixelRatio=1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(MaterialApp(theme:erpTheme(touch:true),
   home:Scaffold(body:SingleChildScrollView(child:TripExecutionPanel(
    client:client,session:session,branchId:b,warehouseId:w,tripId:t)))));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const ValueKey('exec-stop-$o')));
  await tester.pumpAndSettle();
  await tester.tap(find.text('Xác nhận giao'));
  await tester.pumpAndSettle();
  await tester.tap(find.text('Giao đủ hàng xuất').last);
  await tester.pumpAndSettle();
  await tester.tap(find.text('Hẹn giao lại').last);
  await tester.pumpAndSettle();
  expect(find.textContaining('Ngày giao lại:'),findsWidgets);
  await tester.tap(find.text('Xác nhận kết quả giao'));
  await tester.pumpAndSettle();
  expect(posts,1);
  expect(sentTime,matches(RegExp(r'\.[0-9]{3}Z$')));
  expect(tester.takeException(),isNull);
 });

 testWidgets('T5-D delivery quantity, return and COD group typing and post canonical amounts',
 (tester)async{
  final recorded=<String,Map<String,dynamic>>{};
  final client=ErpIdentityClient(apiOrigin:'https://erp.example.test',
   localStore:ErpLocalStore(_MemoryDriver()),
   httpClient:MockClient((req)async{
    if(req.method=='GET'&&req.url.path=='/v1/delivery/execution/read'){
     return http.Response(jsonEncode({'execution':{
      'tripId':t,'tripNo':'TG-001','status':'DEPARTED','revision':3,
      'driverId':d,'assignedDriver':true,'collections':[],
      'stops':[{'orderId':o,'revision':5,'sequenceNo':1,
       'customerName':'Khách A','documentNo':'SO-001',
       'deliveryAddress':'Đường A','remaining':'200000',
       'attempts':[],
       'lines':[{'dispatchId':d,'sourceLine':1,'productName':'Hàng A',
        'baseUnit':'cai','issuedBase':'2500.000000','deliveredBase':'0.000000',
        'returnedBase':'0.000000','onVehicleBase':'2500.000000'}]}]
     }}),200,headers:const {'content-type':'application/json'});
    }
    if(req.method=='POST'&&req.url.path.startsWith('/v1/delivery/execution/')){
     final action=req.url.path.split('/').last;
     recorded[action]=Map<String,dynamic>.from(jsonDecode(req.body) as Map);
     return http.Response('{"id":"server-ack"}',201,
      headers:const {'content-type':'application/json'});
    }
    return http.Response('{}',404);
   }));
  addTearDown(client.dispose);
  final session=IdentitySession(actorId:'driver',token:'test-token',
   installationId:'install-test',expiresAt:DateTime.now().add(const Duration(hours:2)),
   grants:[
    IdentityGrant(roleId:'d',permission:'delivery.execute',branchId:b),
    IdentityGrant(roleId:'m',permission:'delivery.update',branchId:b),
    IdentityGrant(roleId:'r',permission:'inventory.read',branchId:b,warehouseId:w),
    IdentityGrant(roleId:'i',permission:'inventory.post',branchId:b,warehouseId:w),
   ]);
  tester.view.devicePixelRatio=1;
  tester.view.physicalSize=const Size(450,980);
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(MaterialApp(theme:erpTheme(touch:true),
   home:Scaffold(body:SingleChildScrollView(child:TripExecutionPanel(
     client:client,session:session,branchId:b,warehouseId:w,tripId:t)))));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const ValueKey('exec-stop-$o')));
  await tester.pumpAndSettle();
  await tester.tap(find.text('Xác nhận giao'));
  await tester.pumpAndSettle();
  await tester.tap(find.text('Giao đủ hàng xuất').last);
  await tester.pumpAndSettle();
  await tester.tap(find.text('Giao một phần').last);
  await tester.pumpAndSettle();
  await tester.enterText(find.byType(TextFormField).last,'1000.500000');
  await tester.pump();
  expect(find.text('1,000.500000'),findsWidgets);
  await tester.tap(find.text('Xác nhận kết quả giao'));
  await tester.pumpAndSettle();
  final delivered=(recorded['attempt']?['lines'] as List).single as Map;
  expect(delivered['deliveredBase'],'1000.500000');

  // Read-only reload uses server fixture; the posted input must still be
  // normalized at every entry surface, not just on the attempt sheet.
  final stop=find.byKey(const ValueKey('exec-stop-$o'));
  if(find.text('Nhập trả').evaluate().isEmpty){
   await tester.tap(stop);
   await tester.pumpAndSettle();
  }
  await tester.tap(find.text('Nhập trả'));
  await tester.pumpAndSettle();
  final returnFields=find.byType(TextFormField);
  await tester.enterText(returnFields.first,'1000.5');
  await tester.enterText(returnFields.last,'Hàng chưa nhận');
  await tester.pump();
  expect(find.text('1,000.5'),findsWidgets);
  await tester.tap(find.text('Xác nhận đã nhập trả kho'));
  await tester.pumpAndSettle();
  final returned=(recorded['return']?['lines'] as List).single as Map;
  expect(returned['quantityBase'],'1000.5');

  if(find.text('Thu COD').evaluate().isEmpty){
   await tester.tap(stop);
   await tester.pumpAndSettle();
  }
  await tester.tap(find.text('Thu COD'));
  await tester.pumpAndSettle();
  await tester.enterText(find.byType(TextFormField).last,'1000');
  await tester.pump();
  expect(find.text('1,000'),findsWidgets);
  await tester.tap(find.text('Ghi nhận thực thu'));
  await tester.pumpAndSettle();
  expect(recorded['collect']?['amount'],'1000');
  expect(tester.takeException(),isNull);
 });
}
