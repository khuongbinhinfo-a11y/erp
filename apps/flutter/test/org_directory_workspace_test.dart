import 'dart:async';
import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:erp_distribution/ui/org_directory_workspace.dart';
import 'package:erp_distribution/ui/identity_client.dart';

const branch='00000000-0000-4000-8000-000000000001';
const warehouse='00000000-0000-4000-8000-000000000002';
const actor='00000000-0000-4000-8000-000000000003';
void main(){
 testWidgets('Owner sees Vietnamese branch/warehouse names and saves real negative policy', (tester)async{
   final mutations=<Map<String,dynamic>>[];
   const headers={'content-type':'application/json; charset=utf-8'};
   final grants=[
     {'roleId':'r','permission':'identity.roles.manage'},
     {'roleId':'r','permission':'inventory.policy.manage',
      'branchId':branch,'warehouseId':warehouse},
     {'roleId':'r','permission':'inventory.read',
      'branchId':branch,'warehouseId':warehouse},
   ];
   final client=ErpIdentityClient(apiOrigin:'https://erp.example.test',
     httpClient:MockClient((request)async{
      final path=request.url.path;
      if(path=='/v1/admin/policy-scopes'){
        return http.Response(jsonEncode({
         'branches':[{'id':branch,'name':'Chi nhánh chính','code':'MAIN'}],
         'warehouses':[{'id':warehouse,'branchId':branch,'name':'Kho chính','code':'MAIN'}],
         'hasMoreBranches':false,'hasMoreWarehouses':false}),200,headers:headers);
      }
      if(path=='/v1/auth/session'){
        return http.Response(jsonEncode({'actorId':actor,
         'installationId':'00000000-0000-4000-8000-000000000004',
         'loginName':'admin','expiresAt':'2099-01-01T00:00:00Z',
         'grants':grants}),200,headers:headers);
      }
      if(path=='/v1/inventory/guard-policy'&&request.method=='GET'){
        return http.Response(jsonEncode({'policy':{
          'reserveShortageMode':'WARN','negativeIssueMode':'BLOCK','revision':0}}),200,headers:headers);
      }
      if(path=='/v1/inventory/guard-policy'&&request.method=='POST'){
        mutations.add(jsonDecode(request.body) as Map<String,dynamic>);
        expect(request.headers['if-match'],'0');
        expect(request.headers['idempotency-key'],isNotEmpty);
        return http.Response(jsonEncode({'reserveShortageMode':'WARN',
          'negativeIssueMode':'ALLOW','revision':1}),200,headers:headers);
      }
      throw StateError('Unexpected method/path: ${request.method} $path');
   }));
   addTearDown(client.dispose);
   tester.view.devicePixelRatio=1;
   tester.view.physicalSize=const Size(1100,950);
   addTearDown(tester.view.resetDevicePixelRatio);
   addTearDown(tester.view.resetPhysicalSize);
   final session=IdentitySession(actorId:actor,token:'test-token',
    expiresAt:DateTime.now().add(const Duration(hours:1)),grants:const [
      IdentityGrant(roleId:'r',permission:'identity.roles.manage'),
      IdentityGrant(roleId:'r',permission:'inventory.read',
       branchId:branch,warehouseId:warehouse),
      IdentityGrant(roleId:'r',permission:'inventory.policy.manage',
       branchId:branch,warehouseId:warehouse),
    ]);
   await tester.pumpWidget(MaterialApp(home:Scaffold(body:SingleChildScrollView(
     child:OrgDirectoryWorkspace(client:client,session:session,policyOnly:true)))));
   await tester.pumpAndSettle();
   expect(find.text('Chi nhánh chính'),findsNothing);
   expect(find.text('Kho chính'),findsOneWidget);
   expect(find.text('MAIN'),findsNothing);
   expect(find.text('Thêm chi nhánh'),findsNothing);
   expect(find.text('Thêm kho'),findsNothing);
   await tester.tap(find.text('Xuất âm / giữ hàng'));
   await tester.pumpAndSettle();
   expect(find.text('Cho phép xuất vượt tồn'),findsOneWidget);
   await tester.tap(find.text('Không cho phép (mặc định)'));
   await tester.pumpAndSettle();
   await tester.tap(find.text('Cho phép xuất âm có kiểm soát').last);
   await tester.pumpAndSettle();
   await tester.tap(find.text('Lưu chính sách'));
   await tester.pumpAndSettle();
   expect(mutations,hasLength(1));
   expect(mutations.single['negativeIssueMode'],'ALLOW');
   expect(mutations.single['warehouseId'],warehouse);
   expect(tester.takeException(),isNull);
 });
 testWidgets('IA-B organization displays canonical tenant and discards previous session responses',
   (tester)async{
   final oldScopes=Completer<http.Response>();
   final calls=<String>[];
   const headers={'content-type':'application/json; charset=utf-8'};
   final client=ErpIdentityClient(apiOrigin:'https://erp.example.test',
     httpClient:MockClient((req)async{
       calls.add('${req.headers['authorization']} ${req.url.path}');
       if(req.url.path=='/v1/admin/scopes'){
         if(req.headers['authorization']=='Bearer old-token')return oldScopes.future;
         return http.Response(jsonEncode({'branches':[
           {'id':branch,'name':'CN mới','code':'NEW'}],
           'warehouses':[],'hasMoreBranches':false,'hasMoreWarehouses':false,
         }),200,headers:headers);
       }
       if(req.url.path=='/v1/admin/organization'){
         return http.Response(jsonEncode({'organization':{
           'code':'B-NEW','displayName':'Doanh nghiệp mới'
         }}),200,headers:headers);
       }
       throw StateError('Unexpected request ${req.url.path}');
     }));
   addTearDown(client.dispose);
   tester.view.devicePixelRatio=1;
   tester.view.physicalSize=const Size(1100,850);
   addTearDown(tester.view.resetDevicePixelRatio);
   addTearDown(tester.view.resetPhysicalSize);
   IdentitySession session(String id,String token)=>IdentitySession(
     actorId:id,token:token,installationId:id,
     expiresAt:DateTime.now().add(const Duration(hours:1)),
     grants:const [IdentityGrant(roleId:'admin',permission:'identity.roles.manage')]);
   Widget screen(IdentitySession current)=>MaterialApp(home:Scaffold(
     body:SingleChildScrollView(child:OrgDirectoryWorkspace(client:client,session:current))));
   await tester.pumpWidget(screen(session(actor,'old-token')));
   await tester.pump();
   await tester.pumpWidget(screen(session('00000000-0000-4000-8000-000000000005','new-token')));
   await tester.pumpAndSettle();
   expect(find.text('Doanh nghiệp mới'),findsOneWidget);
   expect(find.textContaining('B-NEW'),findsOneWidget);
   expect(find.text('CN mới'),findsOneWidget);
   oldScopes.complete(http.Response(jsonEncode({'branches':[
     {'id':branch,'name':'CN cũ','code':'OLD'}],
     'warehouses':[]}),200,headers:headers));
   await tester.pumpAndSettle();
   expect(find.text('CN cũ'),findsNothing);
   expect(find.text('Doanh nghiệp mới'),findsOneWidget);
   expect(calls,contains('Bearer new-token /v1/admin/organization'));
   expect(tester.takeException(),isNull);
 });

 testWidgets('IA-B same-token warehouse grant change refreshes policy scope without stale names',
   (tester)async{
   var revision=0,reads=0;
   const other='00000000-0000-4000-8000-000000000099';
   const headers={'content-type':'application/json; charset=utf-8'};
   final client=ErpIdentityClient(apiOrigin:'https://erp.example.test',
     httpClient:MockClient((req)async{
       expect(req.url.path,'/v1/admin/policy-scopes');
       reads++;
       return http.Response(jsonEncode({
         'branches':[{'id':branch,'name':'CN A','code':'CN01'}],
         'warehouses':[{
           'id':revision==0?warehouse:other,'branchId':branch,
           'name':revision==0?'Kho đã thu hồi':'Kho mới được cấp',
           'code':revision==0?'OLD':'NEW',
         }],
         'hasMoreBranches':false,'hasMoreWarehouses':false,
       }),200,headers:headers);
     }));
   addTearDown(client.dispose);
   tester.view.devicePixelRatio=1;
   tester.view.physicalSize=const Size(1024,900);
   addTearDown(tester.view.resetDevicePixelRatio);
   addTearDown(tester.view.resetPhysicalSize);
   IdentitySession session(String id)=>IdentitySession(
     actorId:actor,token:'same-token',
     installationId:'00000000-0000-4000-8000-000000000004',
     expiresAt:DateTime.now().add(const Duration(hours:1)),grants:[
       IdentityGrant(roleId:'grant',permission:'inventory.policy.manage',
         branchId:branch,warehouseId:id),
     ]);
   Widget screen(String id)=>MaterialApp(home:Scaffold(
     body:SingleChildScrollView(child:OrgDirectoryWorkspace(
       client:client,session:session(id),policyOnly:true))));
   await tester.pumpWidget(screen(warehouse));
   await tester.pumpAndSettle();
   expect(find.text('Kho đã thu hồi'),findsOneWidget);
   revision=1;
   await tester.pumpWidget(screen(other));
   await tester.pumpAndSettle();
   expect(find.text('Kho đã thu hồi'),findsNothing);
   expect(find.text('Kho mới được cấp'),findsOneWidget);
   expect(reads,2);
   expect(tester.takeException(),isNull);
 });

 testWidgets('0031 owner can edit and retire branch with exact revision and idempotency', (tester)async{
   const headers={'content-type':'application/json; charset=utf-8'};
   final writes=<Map<String,dynamic>>[];
   var active=true,revision=0,displayName='Công ty thử nghiệm';
   final client=ErpIdentityClient(apiOrigin:'https://erp.example.test',
    httpClient:MockClient((req)async{
     if(req.url.path=='/v1/admin/scopes'&&req.method=='GET'){
       return http.Response(jsonEncode({
         'branches':[{'id':branch,'name':'Chi nhánh chính','code':'MAIN',
           'active':active,'revision':revision}],
         'warehouses':[],'hasMoreBranches':false,'hasMoreWarehouses':false
       }),200,headers:headers);
     }
     if(req.url.path=='/v1/admin/organization'&&req.method=='GET'){
       return http.Response(jsonEncode({'organization':{
         'code':'ERP','displayName':displayName,'revision':0
       }}),200,headers:headers);
     }
     if(req.url.path=='/v1/admin/directory/branches/$branch'&&req.method=='PATCH'){
       expect(req.headers['if-match'],revision.toString());
       expect(req.headers['idempotency-key'],isNotEmpty);
       final body=jsonDecode(req.body) as Map<String,dynamic>;
       writes.add(body); active=body['active'] as bool;revision++;
       return http.Response(jsonEncode({'resource':{
         'id':branch,'name':body['name'],'code':'MAIN',
         'active':active,'revision':revision
       }}),200,headers:headers);
     }
     if(req.url.path=='/v1/admin/organization'&&req.method=='PATCH'){
       expect(req.headers['if-match'],'0');
       expect(req.headers['idempotency-key'],isNotEmpty);
       final body=jsonDecode(req.body) as Map<String,dynamic>;
       writes.add(body);displayName=body['displayName'] as String;
       return http.Response(jsonEncode({'organization':{
        'code':'ERP','displayName':displayName,'revision':1
       }}),200,headers:headers);
     }
     throw StateError('Unexpected path ${req.method} ${req.url.path}');
    }));
   addTearDown(client.dispose);
   tester.view.physicalSize=const Size(1100,850);
   tester.view.devicePixelRatio=1;
   addTearDown(tester.view.resetPhysicalSize);
   addTearDown(tester.view.resetDevicePixelRatio);
   final session=IdentitySession(actorId:actor,token:'owner-session',
     expiresAt:DateTime.now().add(const Duration(hours:1)),
     grants:const [IdentityGrant(roleId:'admin',permission:'identity.roles.manage')]);
   await tester.pumpWidget(MaterialApp(home:Scaffold(body:SingleChildScrollView(
     child:OrgDirectoryWorkspace(client:client,session:session)))));
   await tester.pumpAndSettle();
   await tester.tap(find.byTooltip('Sửa / ngừng / mở lại chi nhánh'));
   await tester.pumpAndSettle();
   expect(find.text('Sửa chi nhánh'),findsOneWidget);
   await tester.tap(find.byType(SwitchListTile).first);
   await tester.pumpAndSettle();
   await tester.tap(find.text('Lưu').last);
   await tester.pumpAndSettle();
   expect(writes.single['active'],false);
   expect(find.textContaining('Đã ngừng'),findsWidgets);
   await tester.tap(find.byTooltip('Sửa tên doanh nghiệp'));
   await tester.pumpAndSettle();
   expect(find.text('Sửa tên doanh nghiệp'),findsOneWidget);
   await tester.enterText(find.byType(TextField).last,'Tên doanh nghiệp mới');
   await tester.tap(find.text('Lưu').last);
   await tester.pumpAndSettle();
   expect(writes.last['displayName'],'Tên doanh nghiệp mới');
   expect(find.text('Tên doanh nghiệp mới'),findsOneWidget);
   expect(tester.takeException(),isNull);
 });

}
