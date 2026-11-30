import 'dart:convert';
import 'erp_number_input.dart';

String tripExecutionStatusLabel(Object? status)=>switch(status){
 'LOCKED'=>'Chờ nhận chuyến','ACCEPTED'=>'Đã nhận chuyến',
 'DEPARTED'=>'Đang giao','COMPLETED'=>'Đã hoàn thành',_=>'Chưa sẵn sàng'};
String deliveryAttemptStatusLabel(Object? status)=>switch(status){
 'DELIVERED_FULL'=>'Giao đủ','DELIVERED_PARTIAL'=>'Giao một phần',
 'FAILED'=>'Không giao','RESCHEDULED'=>'Hẹn lại',_=>'Chưa giao'};

String buildTripExecutionPrint(Map<String,dynamic> data){
 final escape=const HtmlEscape(HtmlEscapeMode.element);
 String e(Object? value)=>escape.convert(value?.toString()??'');
 String money(Object? value)=>e(erpGroupedVndText(value));
 final stops=(data['stops'] as List?)??[];
 final rec=(data['completion']??data['reconciliation']) as Map? ??{};
 final rows=StringBuffer();
 for(final raw in stops){
  final stop=raw as Map;
  rows.write('<tr><td colspan="5"><b>${e(stop['documentNo'])} - ${e(stop['customerName'])}</b>'
   '<br>${e(stop['deliveryAddress'])}</td></tr>');
  for(final rawLine in (stop['lines'] as List? ??[])){
   final line=rawLine as Map;
   rows.write('<tr><td>${e(line['productName'])} (${e(line['baseUnit'])})</td>'
    '<td>${e(line['issuedBase'])}</td><td>${e(line['deliveredBase'])}</td>'
    '<td>${e(line['returnedBase'])}</td><td>${e(line['onVehicleBase'])}</td></tr>');
  }
  rows.write('<tr><td colspan="5">Đã thu hiện tại: ${money(stop['paid'])}'
   ' | Còn nợ hiện tại: ${money(stop['remaining'])}</td></tr>');
 }
 return '<!doctype html><html lang="vi"><meta charset="utf-8"><title>Đối soát chuyến</title>'
  '<style>@page{size:A4;margin:12mm}body{font:12px Arial,sans-serif;color:#111}'
  'table{width:100%;border-collapse:collapse}td,th{border:1px solid #888;padding:6px;overflow-wrap:anywhere}'
  'thead{display:table-header-group}tr{break-inside:avoid}.sign{margin-top:35px;display:flex;justify-content:space-around}</style>'
  '<body><h1>BIÊN BẢN ĐỐI SOÁT CHUYẾN</h1>'
  '<p>${e(data['tripNo'])} - ${e(tripExecutionStatusLabel(data['status']))}</p>'
  '<p>Mã chuyến: ${e(data['tripId'])}<br>Thời điểm chốt: ${e(data['completedAt'])}</p>'
  '<p>COD thu: ${money(rec['collectedCash'])} | Đã bàn giao: ${money(rec['handedCash'])}'
  ' | Chưa nộp: ${money(rec['cashOnHand'])}</p>'
  '<p>Công nợ tại thời điểm đối soát: ${money(rec['outstandingReceivable'])}</p>'
  '<table><thead><tr><th>Hàng hóa</th><th>Xuất</th><th>Giao</th><th>Trả</th><th>Trên xe</th></tr></thead>'
  '<tbody>$rows</tbody></table><p>Chốt chuyến không xóa công nợ. Số đã thu/còn nợ hiện tại có thể thay đổi do thu tiếp sau chốt.</p>'
  '<div class="sign"><span>Tài xế</span><span>Kho</span><span>Kế toán / Điều phối</span></div></body></html>';
}
