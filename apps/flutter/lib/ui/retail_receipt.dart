import 'dart:convert';
import 'erp_display.dart';


/// Stable identity for one posted POS refund after a lost HTTP ACK.
String erpRetailReturnKey(Object? checkoutId){
  if(checkoutId is! String ||
      !RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$').hasMatch(checkoutId)){
    throw const FormatException('Mã phiếu bán không hợp lệ');
  }
  return 'pos-return-$checkoutId';
}


/// Sequence-scoped identity: two returns of one sale must have unique keys.
String erpRetailPartialReturnKey(Object? checkoutId,Object? sequence){
  if(checkoutId is! String||
      !RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$').hasMatch(checkoutId)||
      sequence is! int||sequence<0||sequence>=9999){
    throw const FormatException('Mã hoàn từng phần không hợp lệ');
  }
  return 'pos-return-part-$checkoutId-$sequence';
}
BigInt erpRetailReturnThousandths(Object? value){
  if(value is! String||
     !RegExp(r'^(?:0|[1-9][0-9]{0,8})(?:\.[0-9]{1,3})?$').hasMatch(value)){
    throw const FormatException('Số lượng trả không hợp lệ');
  }
  final parts=value.split('.');
  return BigInt.parse(parts.first)*BigInt.from(1000)+
    BigInt.parse(parts.length==2?parts.last.padRight(3,'0'):'000');
}
/// After a lost ACK, match the exact server return sequence/actor/shift/method/lines.
bool erpRetailPartialReturnReadbackMatches(Map<String,dynamic>? receipt,{
  required Object? checkoutId,required Object? actorId,required Object? shiftId,
  required Object? refundMethod,required int expectedReturnCount,
  required List<Map<String,dynamic>> lines,
}){
  if(receipt==null||receipt['id']!=checkoutId||
     receipt['partialReturns'] is! List)return false;
  for(final entry in receipt['partialReturns'] as List){
    if(entry is! Map||entry['sequence']!=expectedReturnCount+1||
       entry['id'] is! String||entry['actorId']!=actorId||
       entry['shiftId']!=shiftId||entry['refundMethod']!=refundMethod||
       entry['amount'] is! String||entry['lines'] is! List)continue;
    final posted=entry['lines'] as List;
    if(posted.length!=lines.length)continue;
    var matches=true;
    for(final line in lines){
      try{
        final target=posted.whereType<Map>().firstWhere((p)=>
          p['lineNo']==line['lineNo']);
        if(erpRetailReturnThousandths(target['quantity'])!=
           erpRetailReturnThousandths(line['quantity']))matches=false;
      }catch(_){matches=false;}
      if(!matches)break;
    }
    if(matches)return true;
  }
  return false;
}

bool erpRetailReturnReadbackMatches(Map<String,dynamic>? serverReceipt,{
  required Object? checkoutId,required Object? actorId,required Object? shiftId,
  required Object? refundMethod,required Object? amount,
}){
  return serverReceipt!=null&&serverReceipt['id']==checkoutId&&
    serverReceipt['returnId'] is String&&
    (serverReceipt['returnId'] as String).isNotEmpty&&
    serverReceipt['returnActorId']==actorId&&serverReceipt['returnShiftId']==shiftId&&
    serverReceipt['returnMethod']==refundMethod&&serverReceipt['returnAmount']==amount;
}


String erpRetailShiftCloseKey(Object? shiftId){
  if(shiftId is! String||
    !RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$').hasMatch(shiftId)){
    throw const FormatException('Mã ca bán không hợp lệ');
  }
  return 'pos-close-$shiftId';
}

String erpRetailShiftCountSuggestion(Object? expectedCash){
  if(expectedCash is! String||BigInt.tryParse(expectedCash)==null){
    throw const FormatException('Tiền dự kiến không hợp lệ');
  }
  // Cash refunds can exceed cash received in a shift; physical cash is never negative.
  return BigInt.parse(expectedCash).isNegative?'0':expectedCash;
}


bool erpRetailShiftOpeningMatches(Map<String,dynamic>? serverShift,{
  required Object? counterName,required Object? openingCash,
}){
  if(serverShift==null||serverShift['id'] is! String||
     !RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$')
       .hasMatch(serverShift['id'] as String)){
    return false;
  }
  final remoteCash=serverShift['openingCash'];
  if(remoteCash is! String||openingCash is! String||
     BigInt.tryParse(remoteCash)==null||BigInt.tryParse(openingCash)==null)return false;
  return serverShift['counterName']==counterName&&
    BigInt.parse(remoteCash)==BigInt.parse(openingCash);
}

/// Thermal receipt generated only from a server-ACK'd canonical POS receipt.
/// This is a proof of sale, not a VAT invoice or a claim that printing succeeded.
String erpRetailReceiptHtml(Map<String,dynamic> receipt){
  final doc=receipt['documentNo'];
  final lines=receipt['lines'];
  if(doc is! String||!RegExp(r'^SO-\d{8}-\d{6}$').hasMatch(doc)||
      lines is! List||lines.isEmpty||
      receipt['total'] is! String||receipt['cashReceived'] is! String||
      receipt['bankAmount'] is! String||receipt['changeDue'] is! String){
    throw const FormatException('Chưa có phiếu POS đã được xác minh');
  }
  const h=HtmlEscape(HtmlEscapeMode.element);
  String e(Object? value)=>h.convert(value?.toString()??'');
  String n(Object? v)=>e(erpNumberText(v));
  final out=StringBuffer('<!doctype html><html lang="vi"><head><meta charset="utf-8">'
    '<meta name="viewport" content="width=device-width,initial-scale=1">'
    '<title>Phiếu bán tại quầy</title><style>'
    '@page{size:80mm auto;margin:4mm}'
    'body{font:12px Arial,sans-serif;margin:0;padding:2mm;color:black}'
    'h1{font-size:16px;text-align:center;margin:6px 0 3px}'
    'p{margin:3px 0}.muted{font-size:11px}'
    'table{border-collapse:collapse;width:100%;table-layout:fixed;margin-top:9px}'
    'th,td{font-size:11px;padding:3px 0;border-bottom:1px dashed #ccc;overflow-wrap:anywhere}'
    'th{text-align:left}td.num,th.num{text-align:right}'
    'section{margin-top:10px;border-top:1px dashed #777;padding-top:5px}'
    '.total{font-size:15px;font-weight:700}'
    '</style></head><body><h1>ERP · PHIẾU BÁN LẺ</h1>');
  out.write('<p style="text-align:center">Số phiếu: ${e(doc)}</p>');
  if(receipt['createdAt']!=null)out.write('<p style="text-align:center">Thời điểm: ${e(erpDateTimeText(receipt['createdAt']))}</p>');
  if(receipt['returnId']!=null||receipt['returnStatus']=='RETURNED')out.write('<p><strong>GIAO DỊCH ĐÃ HOÀN HÀNG</strong></p>');
  else if(receipt['returnStatus']=='PARTIAL')out.write('<p><strong>GIAO DỊCH ĐÃ HOÀN MỘT PHẦN</strong></p>');
  out.write('<table><thead><tr><th style="width:53%">Mặt hàng</th><th class="num">SL</th><th class="num">Tiền</th></tr></thead><tbody>');
  for(final entry in lines){
    if(entry is! Map)throw const FormatException('Dòng phiếu không hợp lệ');
    out.write('<tr><td>${e(entry['productName'])} ${e(entry['sku'])}'
      '<div class="muted">${n(entry['unitPrice'])} ₫ / ${e(entry['unitCode'])}</div></td>'
      '<td class="num">${n(entry['quantity'])}</td>'
      '<td class="num">${n(entry['lineTotal'])}</td></tr>');
  }
  out.write('</tbody></table><section><p class="total">Tổng thanh toán: ${n(receipt['total'])} ₫</p>'
    '<p>Tiền mặt khách đưa: ${n(receipt['cashReceived'])} ₫</p>'
    '<p>Chuyển khoản: ${n(receipt['bankAmount'])} ₫</p>'
    '<p>Tiền thừa trả lại: ${n(receipt['changeDue'])} ₫</p>');
  if(receipt['returnStatus']=='PARTIAL'||receipt['returnStatus']=='RETURNED'){
    if(receipt['returnedAmount'] is String){
      out.write('<p><strong>Tổng tiền đã hoàn: ${n(receipt['returnedAmount'])} ₫</strong></p>');
    }
    if(receipt['partialReturns'] is List){
      for(final item in receipt['partialReturns'] as List){
        if(item is! Map)continue;
        out.write('<p>Lần hoàn ${e(item['sequence'])}: ${n(item['amount'])} ₫ '
          '(${item['refundMethod']=='CASH'?'tiền mặt':'chuyển khoản'})</p>');
      }
    }
  }
  out.write('</section><p class="muted" style="text-align:center">Cảm ơn quý khách!'
    '<br>Phiếu bán hàng · không thay thế hóa đơn thuế</p></body></html>');
  return out.toString();
}
