import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:erp_distribution/ui/company_workspace.dart';
import 'package:erp_distribution/ui/identity_client.dart';
import 'package:erp_distribution/ui/erp_tokens.dart';
import 'package:erp_distribution/ui/erp_shell.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main(){
  test('IA-C delivery rights intersect only at the same branch and warehouse',(){
    const a='00000000-0000-4000-8000-000000000001';
    const b='00000000-0000-4000-8000-000000000002';
    const w='00000000-0000-4000-8000-000000000011';
    const unrelated=[
      IdentityGrant(roleId:'d',permission:'delivery.read',branchId:a),
      IdentityGrant(roleId:'o',permission:'orders.read',branchId:a),
      IdentityGrant(roleId:'i',permission:'inventory.read',branchId:b,warehouseId:w),
    ];
    expect(erpCanDispatchTrips(unrelated),isFalse);
    expect(erpCanViewCompanySection(CompanySection.deliveryTrips,unrelated),isFalse);
    const scoped=[
      IdentityGrant(roleId:'d',permission:'delivery.read',branchId:a),
      IdentityGrant(roleId:'o',permission:'orders.read',branchId:a),
      IdentityGrant(roleId:'i',permission:'inventory.read',branchId:a,warehouseId:w),
    ];
    expect(erpCanDispatchTrips(scoped),isTrue);
    expect(erpCanViewCompanySection(CompanySection.deliveryTrips,scoped),isTrue);
    expect(erpCanViewCompanySection(CompanySection.receivables,scoped),isFalse);
    expect(erpCanViewCompanySection(CompanySection.reports,scoped),isFalse);
  });


  test('T5-D driver eligibility requires execution and warehouse rights in one branch',(){
    const branchA='00000000-0000-4000-8000-000000000001';
    const branchB='00000000-0000-4000-8000-000000000002';
    const warehouse='00000000-0000-4000-8000-000000000011';
    const execute=IdentityGrant(roleId:'driver',permission:'delivery.execute',branchId:branchA);
    const scopedRead=IdentityGrant(roleId:'stock',permission:'inventory.read',
      branchId:branchA,warehouseId:warehouse);
    const otherBranchRead=IdentityGrant(roleId:'stock',permission:'inventory.read',
      branchId:branchB,warehouseId:warehouse);
    expect(erpCanExecuteAssignedTrips([execute,scopedRead]),isTrue);
    expect(erpCanDispatchTrips([execute,scopedRead]),isFalse,
      reason:'Driver execution does not inherit the dispatcher order list');
    expect(erpCanExecuteAssignedTrips([execute,otherBranchRead]),isFalse,
      reason:'Cannot union execution in A with warehouse access in B');
    expect(erpCanExecuteAssignedTrips([execute]),isFalse);
    expect(erpCanExecuteAssignedTrips([scopedRead]),isFalse);
    expect(erpCanExecuteAssignedTrips([
      execute,IdentityGrant(roleId:'stock',permission:'inventory.read',branchId:branchA)
    ]),isFalse,reason:'Unscoped inventory access does not authorize a warehouse');
    expect(erpCanExecuteAssignedTrips([
      IdentityGrant(roleId:'dispatcher',permission:'delivery.read',branchId:branchA),
      scopedRead
    ]),isFalse,reason:'Read permission is not execution permission');
  });

  testWidgets('T5-D assigned driver can open Delivery but not dispatcher workspace',
   (tester)async{
    const branch='00000000-0000-4000-8000-000000000001';
    const warehouse='00000000-0000-4000-8000-000000000011';
    var scopedReads=0,dispatcherReads=0;
    final client=ErpIdentityClient(apiOrigin:'https://erp.example.test',
      httpClient:MockClient((req)async{
        if(req.url.path=='/v1/delivery/execution/scopes'){
          scopedReads++;
          return http.Response('{"warehouses":[]}',200,
            headers:const {'content-type':'application/json'});
        }
        if(req.url.path.startsWith('/v1/delivery/scopes'))dispatcherReads++;
        return http.Response('{}',404);
      }));
    addTearDown(client.dispose);
    final session=IdentitySession(
      actorId:'00000000-0000-4000-8000-000000000009',
      installationId:'00000000-0000-4000-8000-000000000010',
      token:'driver-test-token',
      expiresAt:DateTime.now().add(const Duration(hours:1)),
      grants:const [
        IdentityGrant(roleId:'driver',permission:'delivery.execute',branchId:branch),
        IdentityGrant(roleId:'inventory',permission:'inventory.read',
          branchId:branch,warehouseId:warehouse),
      ]);
    tester.view.devicePixelRatio=1;
    tester.view.physicalSize=const Size(1360,900);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(MaterialApp(theme:erpTheme(touch:false),
      home:ErpShell(session:session,client:client,previewOnly:false)));
    await tester.pump();
    final deliveryNav=find.byKey(const ValueKey('nav-4'));
    expect(deliveryNav,findsOneWidget);
    await tester.tap(deliveryNav);
    await tester.pumpAndSettle();
    expect(find.text('Chuyến giao của tôi'),findsOneWidget);
    expect(find.text('Điều phối giao hàng'),findsNothing);
    expect(scopedReads,1);
    expect(dispatcherReads,0,reason:'Driver must never query broad dispatcher scopes');
    expect(tester.takeException(),isNull);
  });

  testWidgets('T5-D dual-role actor switches dispatcher A and driver B without mixing scopes',
    (tester)async{
    const branchA='00000000-0000-4000-8000-000000000001';
    const branchB='00000000-0000-4000-8000-000000000002';
    const warehouseA='00000000-0000-4000-8000-000000000011';
    const warehouseB='00000000-0000-4000-8000-000000000012';
    var dispatcherReads=0,driverReads=0;
    final client=ErpIdentityClient(apiOrigin:'https://erp.example.test',
      httpClient:MockClient((req)async{
        if(req.url.path=='/v1/delivery/scopes'){
          dispatcherReads++;
          return http.Response('{"branches":[],"warehouses":[]}',200,
            headers:const {'content-type':'application/json'});
        }
        if(req.url.path=='/v1/delivery/execution/scopes'){
          driverReads++;
          return http.Response('{"warehouses":[]}',200,
            headers:const {'content-type':'application/json'});
        }
        return http.Response('{}',404);
      }));
    addTearDown(client.dispose);
    final session=IdentitySession(
      actorId:'00000000-0000-4000-8000-000000000009',
      installationId:'00000000-0000-4000-8000-000000000010',
      token:'dual-role-test-token',
      expiresAt:DateTime.now().add(const Duration(hours:1)),
      grants:const [
        IdentityGrant(roleId:'dispatcher',permission:'delivery.read',branchId:branchA),
        IdentityGrant(roleId:'dispatcher',permission:'orders.read',branchId:branchA),
        IdentityGrant(roleId:'stockA',permission:'inventory.read',branchId:branchA,
          warehouseId:warehouseA),
        IdentityGrant(roleId:'driver',permission:'delivery.execute',branchId:branchB),
        IdentityGrant(roleId:'stockB',permission:'inventory.read',branchId:branchB,
          warehouseId:warehouseB),
      ]);
    tester.view.devicePixelRatio=1;
    tester.view.physicalSize=const Size(1360,900);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(MaterialApp(theme:erpTheme(touch:false),
      home:ErpShell(session:session,client:client,previewOnly:false)));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('nav-4')));
    await tester.pumpAndSettle();
    expect(find.text('Điều phối giao hàng'),findsWidgets);
    expect(dispatcherReads,1);
    expect(driverReads,0);
    expect(find.byKey(const ValueKey('erp-delivery-driver-mode')),findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('erp-delivery-driver-mode')));
    await tester.pumpAndSettle();
    expect(find.text('Chuyến giao của tôi'),findsOneWidget);
    expect(find.text('Điều phối giao hàng'),findsNothing);
    expect(driverReads,1);
    expect(dispatcherReads,1);
    await tester.tap(find.byKey(const ValueKey('erp-delivery-dispatcher-mode')));
    await tester.pumpAndSettle();
    expect(find.text('Điều phối giao hàng'),findsWidgets);
    expect(driverReads,1);
    expect(tester.takeException(),isNull);
  });

  testWidgets('Company groups real pages under tier 1 and tier 2 without fake modules',
    (tester)async{
      tester.view.devicePixelRatio=1;
      tester.view.physicalSize=const Size(1440,900);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(MaterialApp(theme:erpTheme(touch:false),
        home:const Scaffold(body:CompanyWorkspace(previewOnly:true))));
      expect(find.byKey(const ValueKey('company-CompanyGroup.catalog')),findsOneWidget);
      expect(find.byKey(const ValueKey('company-CompanyGroup.warehouse')),findsOneWidget);
      expect(find.byKey(const ValueKey('company-CompanyGroup.personnel')),findsOneWidget);
      expect(find.byKey(const ValueKey('company-sub-CompanySection.products')),findsNothing);
      await tester.tap(find.byKey(const ValueKey('company-CompanyGroup.catalog')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('company-sub-CompanySection.customers')),findsOneWidget);
      expect(find.byKey(const ValueKey('company-sub-CompanySection.products')),findsOneWidget);
      expect(find.byKey(const ValueKey('company-sub-CompanySection.prices')),findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('company-sub-CompanySection.prices')));
      await tester.pumpAndSettle();
      expect(find.text('Chính sách giá bán'),findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('company-CompanyGroup.warehouse')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('company-sub-CompanySection.transfers')),findsOneWidget);
      expect(find.byKey(const ValueKey('company-sub-CompanySection.stocktakes')),findsOneWidget);
      expect(find.byKey(const ValueKey('company-sub-CompanySection.prices')),findsNothing);
      expect(tester.takeException(),isNull);
    });

  testWidgets('RBAC filters out unrelated Company business groups',
    (tester)async{
      const grants=[IdentityGrant(roleId:'catalog',permission:'catalog.read',
        branchId:'00000000-0000-4000-8000-000000000001')];
      await tester.pumpWidget(MaterialApp(home:Scaffold(body:CompanyWorkspace(
        previewOnly:false,grants:grants))));
      expect(find.byKey(const ValueKey('company-CompanyGroup.catalog')),findsOneWidget);
      expect(find.byKey(const ValueKey('company-CompanyGroup.sales')),findsNothing);
      expect(find.byKey(const ValueKey('company-CompanyGroup.warehouse')),findsNothing);
      expect(find.byKey(const ValueKey('company-CompanyGroup.purchasing')),findsNothing);
      expect(find.byKey(const ValueKey('company-CompanyGroup.finance')),findsNothing);
      expect(find.byKey(const ValueKey('company-CompanyGroup.reports')),findsNothing);
      expect(find.byKey(const ValueKey('company-CompanyGroup.personnel')),findsNothing);
      await tester.tap(find.byKey(const ValueKey('company-CompanyGroup.catalog')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('company-sub-CompanySection.customers')),findsOneWidget);
      expect(tester.takeException(),isNull);
    });

  testWidgets('Company tier menus remain usable on 360px viewport',
    (tester)async{
      tester.view.devicePixelRatio=1;
      tester.view.physicalSize=const Size(360,740);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(MaterialApp(theme:erpTheme(touch:true),
        home:const Scaffold(body:CompanyWorkspace(previewOnly:true))));
      final catalog=find.byKey(const ValueKey('company-CompanyGroup.catalog'));
      await tester.ensureVisible(catalog);
      await tester.tap(catalog);
      await tester.pumpAndSettle();
      final product=find.byKey(const ValueKey('company-sub-CompanySection.products'));
      await tester.ensureVisible(product);
      await tester.tap(product);
      await tester.pumpAndSettle();
      expect(find.text('Danh mục sản phẩm'),findsOneWidget);
      expect(tester.takeException(),isNull);
    });
}
