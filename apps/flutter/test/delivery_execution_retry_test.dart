import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:erp_distribution/ui/identity_client.dart';
import 'package:erp_distribution/local/local_driver.dart';
import 'package:erp_distribution/local/local_store.dart';

class _Memory implements AtomicLocalDriver{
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
 test('T5-D reschedule retry replays saved timestamp, body, revision and key after lost ACK',()async{
  const b='11111111-1111-4111-8111-111111111111';
  const w='22222222-2222-4222-8222-222222222222';
  const trip='33333333-3333-4333-8333-333333333333';
  const order='44444444-4444-4444-8444-444444444444';
  var online=false,attempts=0,recoveries=0;
  final keys=<String>[],bodies=<Map<String,dynamic>>[],revisions=<String>[];
  final client=ErpIdentityClient(
   apiOrigin:'https://erp.example.test',localStore:ErpLocalStore(_Memory()),
   httpClient:MockClient((request)async{
    if(request.url.path=='/v1/delivery/execution/recovery'){
     recoveries++;
     return http.Response('{"receipt":null}',200,
      headers:const {'content-type':'application/json'});
    }
    if(request.url.path=='/v1/delivery/execution/attempt'){
     attempts++;
     keys.add(request.headers['idempotency-key']??'');
     revisions.add(request.headers['if-match']??'');
     bodies.add(Map<String,dynamic>.from(jsonDecode(request.body) as Map));
     return online
      ?http.Response('{"id":"server-ack"}',201,
        headers:const {'content-type':'application/json'})
      :http.Response('{"error":{"code":"UNAVAILABLE"}}',503,
        headers:const {'content-type':'application/json'});
    }
    return http.Response('{}',404);
   }));
  addTearDown(client.dispose);
  final session=IdentitySession(actorId:'driver-a',token:'test-token',
   installationId:'install-a',expiresAt:DateTime.now().add(const Duration(hours:2)),
   grants:[
    IdentityGrant(roleId:'d',permission:'delivery.execute',branchId:b),
    IdentityGrant(roleId:'r',permission:'inventory.read',branchId:b,warehouseId:w),
   ]);
  final original=<String,dynamic>{
   'branchId':b,'warehouseId':w,'tripId':trip,'orderId':order,
   'result':'RESCHEDULED','reasonCode':'CUSTOMER_ABSENT',
   'rescheduledFor':'2026-12-03T11:00:00.000Z',
   'lines':[{'dispatchId':'55555555-5555-4555-8555-555555555555',
     'sourceLine':1,'deliveredBase':'0'}],
  };
  await expectLater(client.deliveryExecutionWrite(session,'attempt',original,9),
   throwsA(isA<ErpApiError>().having((e)=>e.status,'status',424)));
  expect(await client.hasDeliveryExecutionPending(session,
   branchId:b,warehouseId:w,tripId:trip),isTrue);
  expect(attempts,1);
  expect(recoveries,1);
  final revoked=IdentitySession(actorId:session.actorId,token:session.token,
   installationId:session.installationId,expiresAt:session.expiresAt,
   grants:[IdentityGrant(roleId:'r',permission:'inventory.read',branchId:b,warehouseId:w)]);
  await expectLater(client.retryDeliveryExecutionPending(revoked,
   branchId:b,warehouseId:w,tripId:trip),
   throwsA(isA<ErpApiError>().having((e)=>e.status,'status',403)));
  expect(attempts,1,reason:'Revoked driver cannot replay a previously saved command');
  online=true;
  final replay=await client.retryDeliveryExecutionPending(session,
   branchId:b,warehouseId:w,tripId:trip);
  expect(replay['id'],'server-ack');
  expect(attempts,2);
  expect(recoveries,2);
  expect(keys.first,isNotEmpty);
  expect(keys.last,keys.first,reason:'Same original Idempotency-Key');
  expect(revisions,['9','9']);
  expect(bodies.last,bodies.first,
   reason:'Exact persisted timestamp, quantity and request body must be replayed');
  expect(bodies.last['rescheduledFor'],'2026-12-03T11:00:00.000Z');
  expect(await client.hasDeliveryExecutionPending(session,
   branchId:b,warehouseId:w,tripId:trip),isFalse,
   reason:'Clear local intent only after a server ACK');
 });
}
