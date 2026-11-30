import 'package:flutter_test/flutter_test.dart';
import 'package:erp_distribution/ui/sales_order_view.dart';

void main(){
  test('order confirmation is not fulfillment, delivery or payment',(){
    final order=<String,dynamic>{'status':'CONFIRMED','versionStatus':'CONFIRMED',
      'fulfillmentStatus':'NOT_ALLOCATED','deliveryStatus':'NOT_DISPATCHED','paymentStatus':'NOT_DUE'};
    expect(erpSalesCanHold(order),isTrue); // historical order without context
    order['deliveryChoice']='MANUAL';
    expect(erpSalesCanHold(order),isFalse);
    expect(erpSalesMatchesFilter(order,'warehouse'),isFalse);
    order['deliveryChoice']='PICKUP';
    expect(erpSalesCanHold(order),isFalse);
    order['deliveryChoice']='TRIP';
    expect(erpSalesCanHold(order),isTrue);
    order.remove('deliveryChoice');
    order['shipping']={'deliveryChoice':'MANUAL'};
    expect(erpSalesCanHold(order),isFalse); // detail projection
    order['shipping']={'deliveryChoice':'TRIP'};
    expect(erpSalesCanHold(order),isTrue);
    expect(erpSalesCanAmendOrCancel(order),isTrue);
    expect(erpSalesMatchesFilter(order,'warehouse'),isTrue);
    expect(erpSalesMatchesFilter(order,'delivery'),isFalse);
    expect(erpSalesMatchesFilter(order,'payment'),isFalse);
    expect(erpSalesProgressText('NOT_DUE','payment'),'Chưa phát sinh phải thu');
    expect(erpSalesProgressText('NOT_ALLOCATED','warehouse'),'Chưa phân bổ');
    order['fulfillmentStatus']='COMPLETED';
    expect(erpSalesCanAmendOrCancel(order),isFalse);
    expect(erpSalesMatchesFilter(order,'delivery'),isTrue);
    expect(erpSalesProgressText('COMPLETED','warehouse'),'Đã xuất kho');
    order['deliveryStatus']='DELIVERED';
    // Legacy collection queue includes delivered NOT_DUE; it is not debt.
    expect(erpSalesMatchesFilter(order,'payment'),isTrue);
    expect(erpSalesMatchesFilter(order,'debt'),isFalse);
    order['paymentStatus']='PAID';
    expect(erpSalesMatchesFilter(order,'payment'),isFalse);
    order['status']='CONFIRMED';
    order['paymentStatus']='PARTIAL';
    order['deliveryStatus']='PARTIAL';
    expect(erpSalesProgressText('PARTIAL','delivery'),'Giao một phần');
    expect(erpSalesMatchesFilter(order,'payment'),isTrue); // T5-A partial AR
    expect(erpSalesMatchesFilter(order,'delivery'),isFalse); // terminal delivery
    order['deliveryStatus']='RETURNED';
    order['paymentStatus']='PAID';
    expect(erpSalesProgressText('RETURNED','delivery'),'Trả hết');
    expect(erpSalesMatchesFilter(order,'payment'),isFalse);
    expect(erpSalesMatchesFilter(order,'delivery'),isFalse);
    order['status']='CANCELLED';
    expect(erpSalesCanHold(order),isFalse);
    expect(erpSalesMatchesFilter(order,'cancelled'),isTrue);
  });
  test('aggregate labels use canonical independent facts, never payment guesses',(){
    final row=<String,dynamic>{
      'status':'CONFIRMED','versionStatus':'CONFIRMED','deliveryChoice':'MANUAL',
      'fulfillmentStatus':'NOT_ALLOCATED','deliveryStatus':'NOT_DISPATCHED','paymentStatus':'NOT_DUE',
    };
    expect(erpSalesStage(row),ErpSalesStage.confirmed);
    expect(erpSalesMatchesFilter(row,'confirmed'),isTrue);
    row['deliveryChoice']='TRIP';
    row['fulfillmentStatus']='ALLOCATED';
    expect(erpSalesStage(row),ErpSalesStage.allocated);
    expect(erpSalesMatchesFilter(row,'confirmed'),isFalse);
    expect(erpSalesMatchesFilter(row,'warehouse'),isTrue);
    row['fulfillmentStatus']='PARTIAL';
    expect(erpSalesStage(row),ErpSalesStage.warehouse);
    expect(erpSalesMatchesFilter(row,'confirmed'),isFalse);
    expect(erpSalesMatchesFilter(row,'warehouse'),isTrue);
    row['deliveryChoice']='MANUAL';
    row['fulfillmentStatus']='COMPLETED';
    expect(erpSalesStage(row),ErpSalesStage.issued);
    expect(erpSalesMatchesFilter(row,'confirmed'),isFalse);
    row['deliveryStatus']='DELIVERED';
    row['paymentStatus']='PARTIAL';
    expect(erpSalesStageText(erpSalesStage(row)),'Hoàn thành · Còn nợ');
    expect(erpSalesProgressText('PARTIAL','payment'),'Còn nợ');
    expect(erpSalesMatchesFilter(row,'debt'),isTrue);
    expect(erpSalesMatchesFilter(row,'completed'),isFalse);
    row['paymentStatus']='PAID';
    expect(erpSalesStage(row),ErpSalesStage.completed);
    expect(erpSalesMatchesFilter(row,'completed'),isTrue);
    expect(erpSalesMatchesFilter(row,'debt'),isFalse);
    expect(erpSalesMatchesFilter(row,'payment'),isFalse);
    row['deliveryStatus']='PARTIAL';
    expect(erpSalesStage(row),ErpSalesStage.completed); // manual terminal after return
    row['deliveryChoice']='TRIP';
    expect(erpSalesStage(row),ErpSalesStage.partialDelivery); // paid so far, not necessarily closed
    expect(erpSalesMatchesFilter(row,'completed'),isFalse);
    row['paymentStatus']='PARTIAL';
    expect(erpSalesStage(row),ErpSalesStage.partialDeliveryDebt);
    expect(erpSalesMatchesFilter(row,'debt'),isTrue);
    row['deliveryStatus']='RETURNED';
    expect(erpSalesStage(row),ErpSalesStage.returned);
    row['versionStatus']='DRAFT';
    expect(erpSalesStage(row),ErpSalesStage.adjusting);
    row['status']='CANCELLED';
    expect(erpSalesStage(row),ErpSalesStage.cancelled);
    expect(erpSalesMatchesFilter(row,'completed'),isFalse);
    expect(erpSalesMatchesFilter(row,'debt'),isFalse);
    row['status']='CONFIRMED';row['versionStatus']='CONFIRMED';
    row.remove('deliveryStatus');
    expect(erpSalesStage(row),ErpSalesStage.unknown);
  });

  test('trip partial dispatch delivery and receivable progress are independent of warehouse',(){
    // dispatchTrip can leave PARTIAL, executeStart accepts any issued rows,
    // then executeAttempt posts partial delivery and receivables.
    for(final stock in ['PARTIAL','COMPLETED']){
      for(final modeInShipping in [false,true]){
        final row=<String,dynamic>{
          'status':'CONFIRMED','versionStatus':'CONFIRMED',
          'fulfillmentStatus':stock,'deliveryStatus':'PARTIAL','paymentStatus':'PARTIAL',
          if(modeInShipping)'shipping':{'deliveryChoice':'TRIP'} else 'deliveryChoice':'TRIP',
        };
        expect(erpSalesStage(row),ErpSalesStage.partialDeliveryDebt);
        expect(erpSalesStageText(erpSalesStage(row)),'Giao một phần · Còn nợ');
        expect(erpSalesMatchesFilter(row,'confirmed'),isFalse);
        expect(erpSalesMatchesFilter(row,'warehouse'),isFalse);
        expect(erpSalesMatchesFilter(row,'completed'),isFalse);
        expect(erpSalesMatchesFilter(row,'debt'),isTrue);
        expect(erpSalesMatchesFilter(row,'payment'),isTrue);
        row['paymentStatus']='PAID';
        expect(erpSalesStage(row),ErpSalesStage.partialDelivery);
        expect(erpSalesMatchesFilter(row,'completed'),isFalse);
        expect(erpSalesMatchesFilter(row,'debt'),isFalse);
        expect(erpSalesMatchesFilter(row,'payment'),isFalse);
        row['paymentStatus']='NOT_DUE';
        expect(erpSalesStage(row),ErpSalesStage.partialDelivery);
        expect(erpSalesMatchesFilter(row,'debt'),isFalse);
        expect(erpSalesMatchesFilter(row,'payment'),isTrue); // legacy collection queue
        row['paymentStatus']='UNKNOWN';
        expect(erpSalesMatchesFilter(row,'debt'),isFalse);
        expect(erpSalesMatchesFilter(row,'payment'),isFalse);
        row['deliveryStatus']='DELIVERED';
        row['paymentStatus']='PARTIAL';
        expect(erpSalesStage(row),ErpSalesStage.debt);
        expect(erpSalesMatchesFilter(row,'debt'),isTrue);
        expect(erpSalesMatchesFilter(row,'payment'),isTrue);
        row['paymentStatus']='PAID';
        expect(erpSalesStage(row),ErpSalesStage.completed);
        expect(erpSalesMatchesFilter(row,'completed'),isTrue);
        row['deliveryStatus']='RETURNED';
        row['paymentStatus']='NOT_DUE';
        expect(erpSalesStage(row),ErpSalesStage.returned);
        expect(erpSalesMatchesFilter(row,'completed'),isFalse);
        expect(erpSalesMatchesFilter(row,'debt'),isFalse);
        row['deliveryStatus']='PARTIAL';
        row['paymentStatus']='PARTIAL';
        row['status']='CANCELLED';
        expect(erpSalesStage(row),ErpSalesStage.cancelled);
        expect(erpSalesMatchesFilter(row,'debt'),isFalse);
        expect(erpSalesMatchesFilter(row,'payment'),isFalse);
      }
    }
    final manual=<String,dynamic>{
      'status':'CONFIRMED','versionStatus':'CONFIRMED','deliveryChoice':'MANUAL',
      'fulfillmentStatus':'PARTIAL','deliveryStatus':'PARTIAL','paymentStatus':'PAID',
    };
    expect(erpSalesStage(manual),ErpSalesStage.partialDelivery);
    expect(erpSalesMatchesFilter(manual,'completed'),isFalse);
    manual['fulfillmentStatus']='COMPLETED';
    expect(erpSalesStage(manual),ErpSalesStage.completed);
  });
}
