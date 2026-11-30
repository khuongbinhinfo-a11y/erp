import 'dart:async';
import 'dart:convert';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:erp_distribution/ui/erp_shell.dart';
import 'package:erp_distribution/ui/erp_tokens.dart';
import 'package:erp_distribution/ui/sales_workspace.dart';
import 'package:erp_distribution/ui/retail_pos_workspace.dart';
import 'package:erp_distribution/local/local_driver.dart';
import 'package:erp_distribution/local/local_store.dart';
import 'package:erp_distribution/ui/identity_client.dart';

class _Memory implements AtomicLocalDriver {
  final data=<String,String>{};
  @override Future<String?> read(String key)async=>data[key];
  @override Future<bool> compareAndSwap(String key,String? expected,String? next)async{
    if(data[key]!=expected)return false;
    if(next==null)data.remove(key);else data[key]=next;
    return true;
  }
  @override Future<void> write(String key,String value)async{data[key]=value;}
  @override Future<void> remove(String key)async{data.remove(key);}
}

const branch='00000000-0000-4000-8000-000000000001';
const customer='00000000-0000-4000-8000-000000000002';
const sku='00000000-0000-4000-8000-000000000003';
const product='00000000-0000-4000-8000-000000000004';
const priceList='00000000-0000-4000-8000-000000000005';
const warehouse='00000000-0000-4000-8000-000000000009';

void main(){
  test('retail quantity stepping remains exact',(){
    expect(erpRetailStepQuantity('1',1),'2');
    expect(erpRetailStepQuantity('1',-1),'1');
    expect(erpRetailStepQuantity('1.125',1),'2.125');
    expect(erpRetailStepQuantity('2.125',-1),'1.125');
    expect(erpRetailStepQuantity('1,000',1),'1,001');
    expect(erpRetailStepQuantity('0.5',-1),'1');
    expect(erpRetailStepQuantity('999999999',1),isNull);
    expect(erpRetailStepQuantity('1.1234',1),isNull);
    expect(erpRetailStepQuantity('abc',1),isNull);
  });

  test('POS change and shortage stay exact for cash and mixed payments',(){
    final extra=erpPosPaymentPreview('24000','30,000','0');
    expect(extra.error,isNull);
    expect(extra.shortage,BigInt.zero);
    expect(extra.changeDue,BigInt.from(6000));
    final split=erpPosPaymentPreview('24000','20000','5000');
    expect(split.error,isNull);
    expect(split.changeDue,BigInt.from(1000));
    final short=erpPosPaymentPreview('24000','10000','5000');
    expect(short.shortage,BigInt.from(9000));
    expect(short.changeDue,BigInt.zero);
    expect(erpPosPaymentPreview('24000','10000','25000').error,isNotNull);
    expect(erpPosPaymentPreview('24000','10.5','0').error,isNotNull);
    expect(erpPosPaymentPreview('24000','10000000000000000','0').error,isNotNull);
  });

  testWidgets('POS has independent catalog and quote-driven basket, never confirms distribution order as paid',(tester)async{
    final calls=<String>[];
    Completer<void>? firstScan;
    int exactScans=0;
    var offline=false;
     var guestPrepares=0;
    final session=IdentitySession(actorId:customer,token:'mock-token',
      installationId:'test-installation',
      expiresAt:DateTime.now().add(const Duration(hours:1)),
      grants:const [
        IdentityGrant(roleId:'create',permission:'orders.create',branchId:branch),
        IdentityGrant(roleId:'read',permission:'orders.read',branchId:branch),
        IdentityGrant(roleId:'catalog',permission:'catalog.read',branchId:branch),
        IdentityGrant(roleId:'stock',permission:'inventory.read',branchId:branch,warehouseId:warehouse),
      ]);
    final client=ErpIdentityClient(apiOrigin:'https://erp.example.test',
      localStore:ErpLocalStore(_Memory()),
      httpClient:MockClient((request)async{
        calls.add(request.method+' '+request.url.path);
        http.Response reply(Map<String,dynamic> value,[int code=200])=>
          http.Response(jsonEncode(value),code,
            headers:{'content-type':'application/json; charset=utf-8'});
        if(offline)return reply({'error':{'code':'OFFLINE','message':'Mất mạng'}},503);
        switch(request.url.path){
          case '/v1/pos/shifts/current':
            return reply({'shift':{'id':'00000000-0000-4000-8000-000000000011',
              'counterName':'Quầy chính','status':'OPEN'}});
          case '/v1/catalog/branches':
            return reply({'items':[{'id':branch,'name':'Chi nhánh 1','code':'MAIN'}]});
          case '/v1/catalog/customers':
            return reply({'items':[{'id':customer,'name':'Khách lẻ','code':'WALK','active':true}]});
          case '/v1/catalog/warehouses':
            return reply({'items':[{'id':warehouse,'name':'Kho chính','code':'MAIN'}]});
          case '/v1/catalog/price-lists':
            return reply({'items':[{'id':priceList,'name':'Giá bán lẻ','code':'RETAIL','active':true}]});
          case '/v1/catalog/products/$product/media':
            expect(request.url.queryParameters['branchId'],branch);
            return reply({'items':[]});
          case '/v1/catalog/r1/skus':
            if(firstScan!=null){
              exactScans++;
              if(exactScans==1)await firstScan.future;
            }
            return reply({'items':[{'id':sku,'productId':product,'code':'SKU-01',
              'productName':'Hàng bán lẻ A','unitCode':'cái',
              'barcode':'8931234567890','active':true}]});
          case '/v1/sales/entry-settings':
            return reply({'settings':{'deliveryChoice':'TRIP',
              'walkInCustomer':null}});
          case '/v1/sales/walk-in':
             guestPrepares++;
             expect(request.headers['idempotency-key'],isNotEmpty);
             return reply({'customer':{'id':customer,'code':'WALK','name':'Khách lẻ','active':true}});
           case '/v1/sales/quote':
            final body=jsonDecode(request.body) as Map<String,dynamic>;
            final lines=body['lines'] as List<dynamic>;
            final quantity=(lines.first as Map)['quantity'].toString();
            final total=(BigInt.parse(quantity)*BigInt.from(12000)).toString();
            return reply({'quote':{'lines':[{'sellSkuId':sku,'unitPrice':'12000',
              'lineTotal':total,
              'priceSignature':'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb'}],
              'subtotal':total,'discountTotal':'0','taxTotal':'0','grandTotal':total}});
          default:return reply({'error':{'code':'NOT_FOUND'}},404);
        }
      }));
    addTearDown(client.dispose);
    tester.view.devicePixelRatio=1;
    tester.view.physicalSize=const Size(360,760);
    // Android cutout/status bar must not cover the full-screen register controls.
    tester.view.padding=const FakeViewPadding(top:36);
    addTearDown(tester.view.resetPadding);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(MaterialApp(theme:erpTheme(touch:true,dark:true),
      home:ErpShell(session:session,client:client,previewOnly:false)));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('erp-mobile-retail-workspace')),findsOneWidget);
    expect(find.byKey(const ValueKey('erp-pos-workspace')),findsOneWidget);
    expect(tester.getTopLeft(find.byKey(const ValueKey('pos-fullscreen-back'))).dy,
      greaterThanOrEqualTo(36),reason:'Status bar must not overlap POS back/toolbar');
    expect(find.byKey(const ValueKey('pos-sku-search')),findsOneWidget);
     expect(find.byKey(const ValueKey('pos-walk-in-quick')),findsOneWidget);
     await tester.tap(find.byKey(const ValueKey('pos-walk-in-quick')));
     await tester.pumpAndSettle();
     expect(guestPrepares,1);
     await tester.tap(find.byKey(const ValueKey('pos-walk-in-quick')));
     await tester.pumpAndSettle();
     expect(guestPrepares,1);
    expect(find.byKey(const ValueKey('sales-sku-search')),findsNothing);
    expect(find.byKey(const ValueKey('sales-create')),findsNothing);
    expect(find.byKey(const ValueKey('pos-checkout-disabled')),findsOneWidget);
    expect(tester.widget<FilledButton>(
      find.byKey(const ValueKey('pos-checkout-disabled'))).onPressed,isNull);
    // A second scanner submission arrives while the first lookup is delayed.
    firstScan=Completer<void>();
    final search=find.byKey(const ValueKey('pos-sku-search'));
    await tester.enterText(search,'8931234567890');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pump();
    expect(exactScans,1);
    await tester.enterText(search,'8931234567890');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pump();
    expect(exactScans,1,reason:'Committed scans are serialized');
    expect(tester.widget<FilledButton>(
      find.byKey(const ValueKey('pos-checkout-disabled'))).onPressed,isNull);
    firstScan.complete();
    await tester.pumpAndSettle();
    expect(exactScans,2);
    firstScan=null;
    expect(find.byKey(const ValueKey('pos-cart')),findsOneWidget);
    expect(find.byKey(const ValueKey('pos-plus-0')),findsOneWidget);
    expect(find.textContaining('24,000 ₫'),findsWidgets);
    final quoteCount=calls.where((x)=>x=='POST /v1/sales/quote').length;
    await tester.tap(find.byKey(const ValueKey('pos-plus-0')));
    await tester.pump();
    expect(tester.widget<FilledButton>(
      find.byKey(const ValueKey('pos-checkout-disabled'))).onPressed,isNull,
      reason:'Stale quote cannot authorize payment');
    await tester.tap(find.byKey(const ValueKey('pos-minus-0')));
    await tester.pumpAndSettle();
    expect(calls.where((x)=>x=='POST /v1/sales/quote').length,quoteCount+1);
    expect(find.textContaining('24,000 ₫'),findsWidgets);
    await tester.tap(find.byKey(const ValueKey('pos-checkout-disabled')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('pos-payment-preview')),findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('pos-cash-received')),'10000');
    await tester.pumpAndSettle();
    expect(find.textContaining('Còn thiếu: 14,000 ₫'),findsOneWidget);
    expect(tester.widget<FilledButton>(
      find.byKey(const ValueKey('pos-confirm-payment'))).onPressed,isNull);
    await tester.enterText(find.byKey(const ValueKey('pos-cash-received')),'30000');
    await tester.pumpAndSettle();
    expect(find.textContaining('Tiền thừa trả khách: 6,000 ₫'),findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('pos-bank-amount')),'5000');
    await tester.pumpAndSettle();
    expect(find.textContaining('Tiền thừa trả khách: 11,000 ₫'),findsOneWidget);
    expect(tester.widget<FilledButton>(
      find.byKey(const ValueKey('pos-confirm-payment'))).onPressed,isNotNull);
    await tester.tap(find.text('Quay lại'));
    await tester.pumpAndSettle();
    expect(calls.where((x)=>x=='POST /v1/sales/quote'),isNotEmpty);
    expect(calls.where((x)=>x.contains('/v1/sales/orders')||
      x.contains('/payment')||x.contains('/issue')||x.contains('/settle')),isEmpty);
    expect(calls.where((x)=>x.contains('/media')),isEmpty,reason:'Mobile never requests photos');
    tester.view.physicalSize=const Size(1100,820);
    await tester.pumpAndSettle();
    // Desktop register keeps product grid and quoted cart visible in parallel.
    expect(find.byKey(const ValueKey('pos-products-grid')),findsOneWidget);
    expect(find.byKey(const ValueKey('pos-grid-item-$sku')),findsOneWidget);
    // Desktop cards give the photo most of the visible area; the old tiny
    // 44px avatar must never return.
    final cardSize=tester.getSize(find.byKey(const ValueKey('pos-grid-item-$sku')));
    final imageSize=tester.getSize(find.byKey(const ValueKey('pos-product-image-$sku')));
    expect(cardSize.height,greaterThanOrEqualTo(250));
    expect(imageSize.width,greaterThanOrEqualTo(120));
    expect(imageSize.height,greaterThanOrEqualTo(120));
    expect(imageSize.height/cardSize.height,greaterThan(0.5));

    expect(calls.where((x)=>x=='GET /v1/catalog/products/$product/media').length,1);
    expect(find.byKey(const ValueKey('pos-cart')),findsOneWidget);
    expect(find.byKey(const ValueKey('pos-plus-0')),findsOneWidget);
    expect(find.textContaining('24,000 ₫'),findsWidgets);
    tester.view.physicalSize=const Size(360,760);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('pos-products-grid')),findsNothing);
    expect(find.byKey(const ValueKey('erp-mobile-navigation')),findsNothing);
    expect(find.byKey(const ValueKey('pos-fullscreen-back')),findsOneWidget);
    expect(find.byKey(const ValueKey('pos-cart')),findsOneWidget);
    expect(find.textContaining('24,000 ₫'),findsWidgets);
    // Verify no RenderFlex overflow as the browser/tablet/device width changes.
    for(final width in <double>[390,430,768,1024,1440,360]){
      tester.view.physicalSize=Size(width,820);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('pos-cart')),findsOneWidget);
      expect(tester.takeException(),isNull,reason:'POS width $width');
    }
    // Two baskets have independent draft lines, and a switch re-quotes.
    await tester.tap(find.byKey(const ValueKey('pos-basket-new')));
    await tester.pumpAndSettle();
    expect(tester.widget<ChoiceChip>(find.byKey(const ValueKey('pos-basket-basket-2'))).selected,isTrue);
    expect(find.byKey(const ValueKey('pos-cart')),findsNothing);
    await tester.enterText(search,'8931234567890');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    expect(find.textContaining('12,000 ₫'),findsWidgets);
    final firstBasket=find.byKey(const ValueKey('pos-basket-basket-1'));
    await tester.ensureVisible(firstBasket);
    await tester.pumpAndSettle();
    await tester.tap(firstBasket.hitTestable());
    await tester.pumpAndSettle();
    expect(tester.widget<ChoiceChip>(firstBasket).selected,isTrue);
    expect(find.textContaining('24,000 ₫'),findsWidgets);
    // Offline cold reopen: previously authorized cached settings/catalog and
    // the same scoped local register restore both drafts, not old quote facts.
    offline=true;
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    await tester.pumpWidget(MaterialApp(theme:erpTheme(touch:true,dark:true),
      home:Scaffold(body:RetailPosWorkspace(client:client,session:session))));
    await tester.pumpAndSettle();
    expect(tester.widget<ChoiceChip>(find.byKey(const ValueKey('pos-basket-basket-1'))).selected,isTrue);
    expect(find.byKey(const ValueKey('pos-plus-0')),findsOneWidget);
    expect(find.textContaining('24,000 ₫'),findsNothing);
    expect(tester.widget<FilledButton>(
      find.byKey(const ValueKey('pos-checkout-disabled'))).onPressed,isNull);
    // The tab strip is horizontally scrollable. On narrow screens a chip
    // can exist in the tree while its center is clipped by the viewport.
    final secondBasket=find.byKey(const ValueKey('pos-basket-basket-2'));
    await tester.ensureVisible(secondBasket);
    await tester.pumpAndSettle();
    expect(secondBasket.hitTestable(),findsOneWidget);
    await tester.tap(secondBasket.hitTestable());
    await tester.pumpAndSettle();
    expect(tester.widget<ChoiceChip>(secondBasket).selected,isTrue);
    expect(find.byKey(const ValueKey('pos-plus-0')),findsOneWidget);
    expect(tester.widget<FilledButton>(
      find.byKey(const ValueKey('pos-checkout-disabled'))).onPressed,isNull);
    expect(calls.where((x)=>x.contains('/v1/pos/checkouts')),isEmpty);
    expect(tester.takeException(),isNull);
  });
}
