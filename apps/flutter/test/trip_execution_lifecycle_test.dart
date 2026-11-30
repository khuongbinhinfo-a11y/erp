import 'dart:convert';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:erp_distribution/ui/identity_client.dart';
import 'package:erp_distribution/ui/trip_execution_panel.dart';
import 'package:erp_distribution/ui/trip_execution_print.dart';
import 'package:erp_distribution/local/local_driver.dart';
import 'package:erp_distribution/local/local_store.dart';

class MemoryDriver implements AtomicLocalDriver{
 final rows=<String,String>{};
 @override Future<String?> read(String key)async=>rows[key];
 @override Future<bool> compareAndSwap(String key,String? expected,String? next)async{
  if(rows[key]!=expected)return false;
  if(next==null)rows.remove(key);else rows[key]=next;return true;
 }
 @override Future<void> write(String key,String value)async{rows[key]=value;}
 @override Future<void> remove(String key)async{rows.remove(key);}
}
const b='11111111-1111-4111-8111-111111111111';
const w='22222222-2222-4222-8222-222222222222';
const t='33333333-3333-4333-8333-333333333333';
void main(){
 test('trip print escapes untrusted fields and retains exact big integer amounts',(){
  final html=buildTripExecutionPrint({'tripId':t,'tripNo':'<img src=x>','status':'COMPLETED',
   'completion':{'collectedCash':'9007199254740993','handedCash':'9007199254740993',
    'cashOnHand':'0','outstandingReceivable':'123'},'stops':[]});
  expect(html,startsWith('<!doctype html>'));
  expect(html,contains('&lt;img src=x&gt;'));
  expect(html,contains('9,007,199,254,740,993'));
  expect(html,contains(t));expect(html, isNot(contains('<script')));
  expect(tripExecutionStatusLabel('COMPLETED'),'Đã hoàn thành');
  expect(deliveryAttemptStatusLabel('RESCHEDULED'),'Hẹn lại');
 });
 testWidgets('assigned driver accepts then departs without dispatcher grants; ACK controls state',(tester)async{
  var state='LOCKED';final actions=<String>[];
  final client=ErpIdentityClient(apiOrigin:'https://erp.example.test',localStore:ErpLocalStore(MemoryDriver()),
   httpClient:MockClient((req)async{
    if(req.method=='GET')return http.Response(jsonEncode({'execution':{
     'tripId':t,'tripNo':'TG-1','status':state,'revision':3,'assignedDriver':true,
     'collections':[],'stops':[]}}),200);
    final action=req.url.path.split('/').last;
    expect(req.headers['if-match'],'3');expect(req.headers['idempotency-key'],isNotEmpty);
    expect((jsonDecode(req.body) as Map)['tripId'],t);
    actions.add(action);state=action=='accept'?'ACCEPTED':'DEPARTED';
    return http.Response(jsonEncode({'tripId':t,'status':state}),201);
   }));
  addTearDown(client.dispose);
  final session=IdentitySession(actorId:'driver',token:'token',installationId:'install',
   expiresAt:DateTime.now().add(const Duration(hours:1)),grants:const [
    IdentityGrant(roleId:'d',permission:'delivery.execute',branchId:b),
    IdentityGrant(roleId:'d',permission:'inventory.read',branchId:b,warehouseId:w)]);
  await tester.pumpWidget(MaterialApp(home:Scaffold(body:SingleChildScrollView(child:
   TripExecutionPanel(client:client,session:session,branchId:b,warehouseId:w,tripId:t)))));
  await tester.pumpAndSettle();
  expect(find.byKey(const ValueKey('trip-accept')),findsOneWidget);
  expect(find.byKey(const ValueKey('trip-depart')),findsNothing);
  await tester.tap(find.byKey(const ValueKey('trip-accept')));await tester.pumpAndSettle();
  expect(actions,['accept']);expect(find.byKey(const ValueKey('trip-accept')),findsNothing);
  await tester.tap(find.byKey(const ValueKey('trip-depart')));await tester.pumpAndSettle();
  expect(actions,['accept','start']);expect(find.byKey(const ValueKey('trip-depart')),findsNothing);
 });
 testWidgets('reconciliation blocks completion until goods and custody match; cancelled confirmation never posts',(tester)async{
  var ready=false,writes=0;
  final client=ErpIdentityClient(apiOrigin:'https://erp.example.test',localStore:ErpLocalStore(MemoryDriver()),
   httpClient:MockClient((req)async{
    if(req.method!='GET'){writes++;return http.Response('{}',500);}
    return http.Response(jsonEncode({'execution':{'tripId':t,'tripNo':'TG-1','status':'DEPARTED',
     'revision':3,'assignedDriver':false,'collections':[],'stops':[],
     'reconciliationToken':'a'*64,'reconciliation':{'canComplete':ready,'remainingSourceCount':0,
      'cashOnHand':ready?'0':'100','outstandingReceivable':'2000','receivablesReconciled':true}}}),200);
   }));
  addTearDown(client.dispose);
  final session=IdentitySession(actorId:'accountant',token:'token',installationId:'install',
   expiresAt:DateTime.now().add(const Duration(hours:1)),grants:const [
    IdentityGrant(roleId:'r',permission:'delivery.reconcile',branchId:b),
    IdentityGrant(roleId:'r',permission:'orders.read',branchId:b),
    IdentityGrant(roleId:'r',permission:'inventory.read',branchId:b,warehouseId:w)]);
  await tester.pumpWidget(MaterialApp(home:Scaffold(body:SingleChildScrollView(child:
   TripExecutionPanel(client:client,session:session,branchId:b,warehouseId:w,tripId:t)))));
  await tester.pumpAndSettle();
  FilledButton button()=>tester.widget<FilledButton>(find.byKey(const ValueKey('trip-complete')));
  expect(button().onPressed,isNull);ready=true;
  await tester.tap(find.text('Đối chiếu'));await tester.pumpAndSettle();
  expect(button().onPressed,isNotNull);
  await tester.tap(find.byKey(const ValueKey('trip-complete')));await tester.pumpAndSettle();
  expect(find.byType(AlertDialog),findsOneWidget);
  await tester.tap(find.text('Hủy'));await tester.pumpAndSettle();expect(writes,0);
 });
}
