import 'package:flutter_test/flutter_test.dart';
import 'package:erp_distribution/ui/retail_receipt.dart';

void main(){
  test('open shift readback must match canonical server id, counter and money',(){
    const shift={'id':'00000000-0000-4000-8000-000000000333',
      'counterName':'Quầy chính','openingCash':'100'};
    bool matches(Map<String,dynamic>? value)=>erpRetailShiftOpeningMatches(value,
      counterName:'Quầy chính',openingCash:'100');
    expect(matches(shift),isTrue);
    expect(matches({...shift,'openingCash':'000100'}),isTrue);
    expect(matches({...shift,'counterName':'Quầy phụ'}),isFalse);
    expect(matches({...shift,'openingCash':'200'}),isFalse);
    expect(matches({...shift,'id':'wrong-id'}),isFalse);
    expect(matches(null),isFalse);
  });

  test('expected cash may be negative after a supported cash refund',(){
    expect(erpRetailShiftCountSuggestion('-1000'),'0');
    expect(erpRetailShiftCountSuggestion('0'),'0');
    expect(erpRetailShiftCountSuggestion('1600'),'1600');
    for(final invalid in [null,'', 'not-cash','1.5']){
      expect(()=>erpRetailShiftCountSuggestion(invalid),throwsFormatException);
    }
  });
  test('closing a shift always uses one stable idempotency key',(){
    const shift='00000000-0000-4000-8000-000000000333';
    expect(erpRetailShiftCloseKey(shift),'pos-close-$shift');
    expect(erpRetailShiftCloseKey(shift),erpRetailShiftCloseKey(shift));
    for(final value in [null,'', '../other','bad-id',
      '00000000-0000-4000-8000-000000000333x']){
      expect(()=>erpRetailShiftCloseKey(value),throwsFormatException);
    }
  });

  test('refund readback must belong to the same checkout, cashier and shift',(){
    const checkout='00000000-0000-4000-8000-000000000111';
    const actor='00000000-0000-4000-8000-000000000222';
    const shift='00000000-0000-4000-8000-000000000333';
    const receipt={'id':checkout,'returnId':'00000000-0000-4000-8000-000000000444',
      'returnActorId':actor,'returnShiftId':shift,'returnMethod':'CASH','returnAmount':'2000'};
    bool matches(Map<String,dynamic>? value)=>erpRetailReturnReadbackMatches(value,
      checkoutId:checkout,actorId:actor,shiftId:shift,refundMethod:'CASH',amount:'2000');
    expect(matches(receipt),isTrue);
    expect(matches({...receipt,'returnActorId':'other-cashier'}),isFalse);
    expect(matches({...receipt,'returnShiftId':'other-shift'}),isFalse);
    expect(matches({...receipt,'returnMethod':'BANK_TRANSFER'}),isFalse);
    expect(matches({...receipt,'returnAmount':'1000'}),isFalse);
    expect(matches({...receipt,'id':'other-checkout'}),isFalse);
    expect(matches({...receipt,'returnId':null}),isFalse);
    expect(matches(null),isFalse);
  });

  test('POS refund uses stable checkout key and refuses malformed identity',(){
    const checkout='00000000-0000-4000-8000-000000000111';
    expect(erpRetailReturnKey(checkout),'pos-return-$checkout');
    expect(erpRetailReturnKey(checkout),erpRetailReturnKey(checkout));
    for(final value in [null,'', 'debug', '../invalid','00000000-0000-4000-8000-000000000111x']){
      expect(()=>erpRetailReturnKey(value),throwsFormatException);
    }
  });

  test('POS receipt is escaped, local-only and states payment and change exactly',(){
    final html=erpRetailReceiptHtml({
      'documentNo':'SO-20261126-000001',
      'createdAt':'2026-11-26T14:00:00Z',
      'total':'2000','cashReceived':'2500','bankAmount':'0','changeDue':'500',
      'lines':[{'productName':'Nước <script>alert(1)</script>','sku':'S-01',
        'unitCode':'chai','quantity':'2.000','unitPrice':'1000',
        'lineTotal':'2000'}],
    });
    expect(html,startsWith('<!doctype html>'));
    expect(html,contains('2,000'));
    expect(html,contains('2,500'));
    expect(html,contains('500'));
    expect(html,contains('Nước &lt;script&gt;'));
    expect(html,contains('Phiếu bán hàng'));
    expect(html,contains('không thay thế hóa đơn thuế'));
    expect(html.contains('<script'),isFalse);
    expect(html.contains('https://'),false);
  });
  test('unacknowledged, malformed or missing server lines cannot be printed',(){
    expect(()=>erpRetailReceiptHtml({'documentNo':'SO-20261126-000001',
      'total':'2000','cashReceived':'2000','bankAmount':'0','changeDue':'0',
      'lines':[]}),throwsFormatException);
    expect(()=>erpRetailReceiptHtml({'documentNo':'draft',
      'total':'2000','cashReceived':'2000','bankAmount':'0','changeDue':'0',
      'lines':[{'productName':'X','lineTotal':'2000'}]}),throwsFormatException);
  });
  test('partial POS refunds use a stable sequence-scoped key',(){
    const checkout='00000000-0000-4000-8000-000000000111';
    expect(erpRetailPartialReturnKey(checkout,0),'pos-return-part-$checkout-0');
    expect(erpRetailPartialReturnKey(checkout,1),'pos-return-part-$checkout-1');
    expect(erpRetailPartialReturnKey(checkout,0),
      isNot(erpRetailPartialReturnKey(checkout,1)));
    for(final invalid in [null,'wrong-checkout','00000000-0000-4000-8000-000000000111x']){
      expect(()=>erpRetailPartialReturnKey(invalid,0),throwsFormatException);
    }
    expect(()=>erpRetailPartialReturnKey(checkout,-1),throwsFormatException);
    expect(()=>erpRetailPartialReturnKey(checkout,9999),throwsFormatException);
  });

  test('partial return quantities preserve three decimals without doubles',(){
    expect(erpRetailReturnThousandths('2'),BigInt.from(2000));
    expect(erpRetailReturnThousandths('0.125'),BigInt.from(125));
    expect(erpRetailReturnThousandths('2.5'),BigInt.from(2500));
    expect(erpRetailReturnThousandths('0'),BigInt.zero);
    for(final raw in ['-1','1.1234','1,000','2.','01','2x',null]){
      expect(()=>erpRetailReturnThousandths(raw),throwsFormatException);
    }
  });

  test('partial lost-ACK readback matches exact posted actor and line quantity',(){
    const checkout='00000000-0000-4000-8000-000000000111';
    const actor='00000000-0000-4000-8000-000000000222';
    const shift='00000000-0000-4000-8000-000000000333';
    const returned={
      'id':'00000000-0000-4000-8000-000000000444',
      'sequence':1,'actorId':actor,'shiftId':shift,'refundMethod':'CASH',
      'amount':'1000','lines':[{'lineNo':1,'quantity':'1.000','amount':'1000'}],
    };
    final receipt={'id':checkout,'partialReturns':[returned]};
    final selected=<Map<String,dynamic>>[{'lineNo':1,'quantity':'1'}];
    bool match(Map<String,dynamic>? value,{Object? method='CASH',int count=0,
      List<Map<String,dynamic>>? lines})=>
      erpRetailPartialReturnReadbackMatches(value,
        checkoutId:checkout,actorId:actor,shiftId:shift,
        refundMethod:method,expectedReturnCount:count,lines:lines??selected);
    expect(match(receipt),isTrue);
    expect(match(receipt,count:1),isFalse);
    expect(match(receipt,method:'BANK_TRANSFER'),isFalse);
    expect(match({'id':checkout,'partialReturns':[{...returned,'actorId':'other'}]}),isFalse);
    expect(match(receipt,lines:[{'lineNo':1,'quantity':'0.5'}]),isFalse);
    expect(match(receipt,lines:[{'lineNo':2,'quantity':'1'}]),isFalse);
    expect(match(null),isFalse);
    final partialHtml=erpRetailReceiptHtml({
      'documentNo':'SO-20261126-000001',
      'total':'2000','cashReceived':'2000','bankAmount':'0','changeDue':'0',
      'returnStatus':'PARTIAL',
      'lines':[{'productName':'A','sku':'A1','unitCode':'cai',
        'quantity':'2','unitPrice':'1000','lineTotal':'2000'}],
    });
    expect(partialHtml,contains('ĐÃ HOÀN MỘT PHẦN'));
  });

}
