/// Read-only display projections of the server's independent order states.
/// Do not infer goods issued or receivables from order confirmation.
String erpSalesProgressText(Object? code,String type)=>switch(type){
  'warehouse'=>switch(code){
    'NOT_ALLOCATED'=>'Chưa phân bổ','PARTIAL'=>'Phân bổ một phần',
    'ALLOCATED'=>'Đã phân bổ','COMPLETED'=>'Đã xuất kho',_=>'Chưa xác định'},
  'delivery'=>switch(code){
    'NOT_DISPATCHED'=>'Chưa giao','PARTIAL'=>'Giao một phần',
    'DELIVERED'=>'Đã giao','RETURNED'=>'Trả hết',_=>'Chưa xác định'},
  'payment'=>switch(code){
    'NOT_DUE'=>'Chưa phát sinh phải thu','PARTIAL'=>'Còn nợ',
    'PAID'=>'Đã thanh toán',_=>'Chưa xác định'},
  _=>'Chưa xác định',
};
/// Presentation only: never substitute this projection for server mutation guards.
enum ErpSalesStage {
  draft, adjusting, confirmed, allocated, warehouse, issued,
  partialDelivery, partialDeliveryDebt, delivered, debt, completed, returned, cancelled, unknown,
}

ErpSalesStage erpSalesStage(Map<String,dynamic> row){
  final status=row['status'],version=row['versionStatus'];
  if(status=='CANCELLED')return ErpSalesStage.cancelled;
  if(version=='DRAFT'&&status=='CONFIRMED')return ErpSalesStage.adjusting;
  if(status=='DRAFT'&&version=='DRAFT')return ErpSalesStage.draft;
  if(status!='CONFIRMED'||version!='CONFIRMED')return ErpSalesStage.unknown;
  final warehouse=row['fulfillmentStatus'],delivery=row['deliveryStatus'],payment=row['paymentStatus'];
  if(delivery=='RETURNED')return ErpSalesStage.returned;
  // TRIP can depart and deliver after a partial dispatch. Delivery and AR
  // are independent server facts, not gated on complete warehouse fulfillment.
  // Only a terminal MANUAL partial completion is equivalent to delivered.
  final terminal=delivery=='DELIVERED'||
    (delivery=='PARTIAL'&&warehouse=='COMPLETED'&&erpSalesDeliveryChoice(row)=='MANUAL');
  if(terminal){
    if(payment=='PAID')return ErpSalesStage.completed;
    if(payment=='PARTIAL')return ErpSalesStage.debt;
    return ErpSalesStage.delivered;
  }
  if(delivery=='PARTIAL')return payment=='PARTIAL'?
    ErpSalesStage.partialDeliveryDebt:ErpSalesStage.partialDelivery;
  if(warehouse=='COMPLETED'&&delivery=='NOT_DISPATCHED'&&payment=='NOT_DUE')
    return ErpSalesStage.issued;
  if(delivery=='NOT_DISPATCHED'&&payment=='NOT_DUE'){
    if(warehouse=='NOT_ALLOCATED')return ErpSalesStage.confirmed;
    if(warehouse=='ALLOCATED')return ErpSalesStage.allocated;
    if(warehouse=='PARTIAL')return ErpSalesStage.warehouse;
  }
  return ErpSalesStage.unknown;
}

String erpSalesStageText(ErpSalesStage stage)=>switch(stage){
  ErpSalesStage.draft=>'Đang lập',
  ErpSalesStage.adjusting=>'Đang điều chỉnh',
  ErpSalesStage.confirmed=>'Đã xác nhận',
  ErpSalesStage.allocated=>'Đã phân bổ',
  ErpSalesStage.warehouse=>'Đang xử lý kho',
  ErpSalesStage.issued=>'Đã xuất',
  ErpSalesStage.partialDelivery=>'Giao một phần',
  ErpSalesStage.partialDeliveryDebt=>'Giao một phần · Còn nợ',
  ErpSalesStage.delivered=>'Đã giao',
  ErpSalesStage.debt=>'Hoàn thành · Còn nợ',
  ErpSalesStage.completed=>'Hoàn thành',
  ErpSalesStage.returned=>'Trả hết',
  ErpSalesStage.cancelled=>'Đã hủy',
  ErpSalesStage.unknown=>'Chưa rõ tiến độ',
};

bool erpSalesHasDebt(Map<String,dynamic> row)=>
  row['status']=='CONFIRMED'&&row['versionStatus']=='CONFIRMED'&&
  const ['DELIVERED','PARTIAL'].contains(row['deliveryStatus'])&&
  row['paymentStatus']=='PARTIAL';

bool erpSalesCanAmendOrCancel(Map<String,dynamic> row)=>
  row['status']!='CANCELLED'&&
  row['fulfillmentStatus']=='NOT_ALLOCATED'&&
  row['deliveryStatus']=='NOT_DISPATCHED'&&row['paymentStatus']=='NOT_DUE';

Object? erpSalesDeliveryChoice(Map<String,dynamic> row){
  final shipping=row['shipping'];
  return row['deliveryChoice']??(shipping is Map?shipping['deliveryChoice']:null);
}
bool erpSalesCanHold(Map<String,dynamic> row)=>
  (erpSalesDeliveryChoice(row)==null||erpSalesDeliveryChoice(row)=='TRIP')&&
  row['status']=='CONFIRMED'&&row['versionStatus']=='CONFIRMED'&&
  const ['NOT_ALLOCATED','PARTIAL','ALLOCATED'].contains(row['fulfillmentStatus'])&&
  row['deliveryStatus']=='NOT_DISPATCHED';

bool erpSalesMatchesFilter(Map<String,dynamic> row,String filter)=>switch(filter){
  'entry'=>row['versionStatus']=='DRAFT'&&row['status']!='CANCELLED',
  'confirmed'=>erpSalesStage(row)==ErpSalesStage.confirmed,
  'completed'=>erpSalesStage(row)==ErpSalesStage.completed,
  'debt'=>erpSalesHasDebt(row),
  'warehouse'=>erpSalesCanHold(row),
  'delivery'=>row['status']=='CONFIRMED'&&row['versionStatus']=='CONFIRMED'&&
    row['fulfillmentStatus']=='COMPLETED'&&
    row['deliveryStatus']=='NOT_DISPATCHED',
  // Keep the legacy collection queue for delivered orders not yet marked paid,
  // including historical NOT_DUE rows. Only the debt filter claims receivables.
  'payment'=>row['status']=='CONFIRMED'&&row['versionStatus']=='CONFIRMED'&&
    const ['DELIVERED','PARTIAL'].contains(row['deliveryStatus'])&&
    const ['NOT_DUE','PARTIAL'].contains(row['paymentStatus']),
  'cancelled'=>row['status']=='CANCELLED',
  _=>true,
};
