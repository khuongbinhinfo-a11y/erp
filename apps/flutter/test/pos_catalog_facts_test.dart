import 'dart:async';
import 'dart:convert';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:erp_distribution/ui/identity_client.dart';
import 'package:erp_distribution/ui/pos_catalog_facts.dart';

const branch='00000000-0000-4000-8000-000000000001';
const customer='00000000-0000-4000-8000-000000000002';
const sku='00000000-0000-4000-8000-000000000003';
const product='00000000-0000-4000-8000-000000000004';
const list='00000000-0000-4000-8000-000000000005';
const warehouse='00000000-0000-4000-8000-000000000009';
IdentitySession session({bool stock=true, String actor='actor', String stockWarehouse=warehouse}) =>
  IdentitySession(actorId:actor,token:'test-session-$actor',installationId:'installation',
    expiresAt:DateTime.now().add(const Duration(hours:1)),grants:[
      const IdentityGrant(roleId:'read',permission:'catalog.read',branchId:branch),
      if(stock)IdentityGrant(roleId:'stock',permission:'inventory.read',branchId:branch,warehouseId:stockWarehouse),
    ]);
http.Response reply(Map<String,dynamic> value,[int status=200]) => http.Response(
  jsonEncode(value),status,headers:{'content-type':'application/json; charset=utf-8'});
Map<String,dynamic> quote(http.Request request,{String price='12000',String factor='12'}) {
  final body=jsonDecode(request.body) as Map<String,dynamic>;
  return {'quote':{'sellSkuId':body['sellSkuId'],'productId':product,
    'customerId':body['customerId'],'priceListId':body['priceListId'],'quantity':body['quantity'],
    'currency':'VND','unitPrice':price,'unitCode':'thùng','conversionToBase':factor,
    'priceSignature':'not-a-checkout-signature'}};
}
PosCatalogReader reader(ErpIdentityClient client,{IdentitySession? identity, DateTime Function()? clock}) =>
  PosCatalogReader(client:client,session:identity??session(),branch:branch,warehouse:warehouse,
    customer:customer,priceList:list,clock:clock);
void main(){
  test('stock conversion is exact beyond double range and exposes approximation',(){
    expect(posAvailableInSellingUnit('9007199254740993','1')?.quantity,'9007199254740993');
    expect(posAvailableInSellingUnit('25','12'),(quantity:'2.083333',approximate:true));
    expect(posAvailableInSellingUnit('-25','12'),(quantity:'-2.083333',approximate:true));
    expect(posAvailableInSellingUnit('0.125000','0.250000'),(quantity:'0.5',approximate:false));
    expect(posAvailableInSellingUnit('0','12'),(quantity:'0',approximate:false));
    expect(posAvailableInSellingUnit('1','0'),isNull);
    expect(posAvailableInSellingUnit('NaN','1'),isNull);
    expect(posAvailableInSellingUnit('1e6','1'),isNull);
  });
  test('same SKU deduplicates price and product stock; no mutation endpoints',()async{
    var prices=0,stocks=0;
    final client=ErpIdentityClient(apiOrigin:'https://erp.example.test',httpClient:MockClient((request)async{
      if(request.url.path=='/v1/catalog/r1/resolve'){
        prices++;
        expect(jsonDecode(request.body)['quantity'],'1');
        expect(request.headers['idempotency-key'],isNull);
        return reply(quote(request));
      }
      expect(request.method,'GET');
      expect(request.url.path,'/v1/inventory/stock-scopes');
      expect(request.url.queryParameters['warehouseId'],warehouse);
      expect(request.url.queryParameters['productId'],product);
      stocks++;
      return reply({'stock':{'available':'25.000000'}});
    }));
    final service=reader(client);
    addTearDown(service.dispose);addTearDown(client.dispose);
    final values=await Future.wait([service.load(sku,product),service.load(sku,product),
      service.load('00000000-0000-4000-8000-000000000006',product)]);
    expect(prices,2);expect(stocks,1);
    expect(values.first.unitPrice,'12000');
    expect(values.first.available,'2.083333');
    expect(values.first.approximate,isTrue);
    expect(values.first.stockUnit,'thùng');
  });
  test('expired facts are re-read and failure never reuses old price or claims zero stock',()async{
    var time=DateTime.now(),offline=false,reads=0;
    final client=ErpIdentityClient(apiOrigin:'https://erp.example.test',httpClient:MockClient((request)async{
      reads++;
      if(offline)return reply({'error':{'code':'OFFLINE','message':'Offline'}},503);
      return request.method=='POST'?reply(quote(request)):
        reply({'stock':{'available':'0.000000'}});
    }));
    final service=reader(client,clock:()=>time);
    addTearDown(service.dispose);addTearDown(client.dispose);
    expect((await service.load(sku,product)).available,'0');
    expect(reads,2);
    time=time.add(const Duration(seconds:31));offline=true;
    final failed=await service.load(sku,product);
    expect(reads,4);expect(failed.unitPrice,isNull);expect(failed.available,isNull);
  });
  test('wrong warehouse grant prevents stock request; absent price context remains unknown',()async{
    var stockCalls=0;
    final client=ErpIdentityClient(apiOrigin:'https://erp.example.test',httpClient:MockClient((request)async{
      if(request.method=='GET')stockCalls++;
      return reply(quote(request));
    }));
    final service=reader(client,identity:session(stockWarehouse:'different-warehouse'));
    addTearDown(service.dispose);addTearDown(client.dispose);
    final value=await service.load(sku,product);
    expect(value.unitPrice,'12000');expect(value.stockAllowed,isFalse);
    expect(value.available,isNull);expect(stockCalls,0);
    final noContext=PosCatalogReader(client:client,session:session(stock:false),
      branch:branch,warehouse:warehouse,customer:null,priceList:list);
    addTearDown(noContext.dispose);
    final empty=await noContext.load(sku,product);
    expect(empty.unitPrice,isNull);expect(empty.available,isNull);
  });
  test('mismatched quote identity is rejected while valid stock remains independent',()async{
    final client=ErpIdentityClient(apiOrigin:'https://erp.example.test',httpClient:MockClient((request)async{
      if(request.method=='POST'){
        final response=quote(request);
        (response['quote'] as Map)['customerId']='different-customer';
        return reply(response);
      }
      return reply({'stock':{'available':'13.000001'}});
    }));
    final service=reader(client);
    addTearDown(service.dispose);addTearDown(client.dispose);
    final value=await service.load(sku,product);
    expect(value.unitPrice,isNull);expect(value.available,'13.000001');
    expect(value.stockUnit,'ĐVT gốc');expect(value.approximate,isFalse);
  });
  test('bounded queue retires queued and late old-scope reads without exposing results',()async{
    final gate=Completer<void>();var active=0,maximum=0,calls=0;
    final client=ErpIdentityClient(apiOrigin:'https://erp.example.test',httpClient:MockClient((request)async{
      calls++;active++;if(active>maximum)maximum=active;
      await gate.future;active--;
      return request.method=='POST'?reply(quote(request)):
        reply({'stock':{'available':'25'}});
    }));
    final service=reader(client);
    addTearDown(service.dispose);addTearDown(client.dispose);
    final pending=List.generate(20,(i)=>service.load('sku-$i','product-$i'));
    await Future<void>.delayed(Duration.zero);
    expect(maximum,lessThanOrEqualTo(PosCatalogReader.maxConcurrent));
    expect(calls,PosCatalogReader.maxConcurrent);
    service.dispose();gate.complete();
    final results=await Future.wait(pending);
    expect(calls,PosCatalogReader.maxConcurrent);
    expect(results.every((v)=>v.unitPrice==null&&v.available==null),isTrue);
  });
  testWidgets('scope change clears prior facts immediately; late result and expiry cannot restore them',(tester)async{
    final old=Completer<void>();
    final client=ErpIdentityClient(apiOrigin:'https://erp.example.test',httpClient:MockClient((request)async{
      if(request.method=='POST'){
        final c=jsonDecode(request.body)['customerId'];
        if(c==customer)await old.future;
        return reply(quote(request,price:c==customer?'12000':'19000',factor:'1'));
      }
      return reply({'stock':{'available':'7'}});
    }));
    addTearDown(client.dispose);
    final identity=session();
    Widget app(String c,{int revision=0})=>MaterialApp(home:Scaffold(body:PosFactsScope(
      client:client,session:identity,branch:branch,warehouse:warehouse,
      customer:c,priceList:list,basket:'basket',revision:revision,
      child:const PosSkuFacts(skuId:sku,productId:product))));
    await tester.pumpWidget(app(customer));await tester.pump();
    await tester.pumpWidget(app('00000000-0000-4000-8000-000000000008'));
    await tester.pumpAndSettle();
    expect(find.text('19,000 ₫ / thùng'),findsOneWidget);
    old.complete();await tester.pumpAndSettle();
    expect(find.textContaining('12,000'),findsNothing);
    await tester.pump(const Duration(seconds:31));
    expect(find.text('Giá cần làm mới'),findsOneWidget);
    expect(find.text('Tồn cần làm mới'),findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    expect(tester.takeException(),isNull);
  });
}
