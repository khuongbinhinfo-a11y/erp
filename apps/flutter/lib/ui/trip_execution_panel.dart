import 'package:material_ui/material_ui.dart';
import 'identity_client.dart';
import 'erp_number_input.dart';
import 'trip_execution_print.dart';
import 'sales_print_web_stub.dart' if (dart.library.js_interop) 'sales_print_web.dart';

/// Server contract accepts exactly three fractional digits, not Dart native
/// microseconds. Truncate to millisecond precision before ISO formatting.
String formatTripRescheduleTimestamp(DateTime value){
 final utc=DateTime.fromMillisecondsSinceEpoch(
  value.toUtc().millisecondsSinceEpoch,isUtc:true);
 final iso=utc.toIso8601String();
 return iso.contains('.')?iso:iso.replaceFirst('Z','.000Z');
}

/// Chuyến đã khóa: chỉ đọc số lượng server, không giả lập chứng từ/offline ACK.
class TripExecutionPanel extends StatefulWidget{
 final ErpIdentityClient client;final IdentitySession session;
 final String branchId,warehouseId,tripId;
 const TripExecutionPanel({super.key,required this.client,required this.session,
  required this.branchId,required this.warehouseId,required this.tripId});
 @override State<TripExecutionPanel> createState()=>_TripExecutionPanelState();
}
class _TripExecutionPanelState extends State<TripExecutionPanel>{
 Map<String,dynamic>? execution;
 bool loading=true,busy=false,pending=false;String? error;
 int epoch=0;
 bool get blocked=>busy||pending;
 String message(ErpApiError e)=>switch(e.code){
  'TRIP_ACCEPTANCE_REQUIRED'=>'Tài xế cần nhận chuyến trước khi xuất phát.',
  'TRIP_RECONCILIATION_STALE'=>'Số liệu vừa thay đổi. Tải lại đối soát trước khi chốt.',
  'TRIP_GOODS_UNSETTLED'=>'Còn hàng trên xe hoặc chứng từ kho chưa khớp.',
  'TRIP_COD_UNSETTLED'=>'COD chưa bàn giao đủ; chưa thể chốt chuyến.',
  'TRIP_ALREADY_COMPLETED'=>'Chuyến đã chốt. Kế toán dùng Thu tiếp để nhận tiền còn nợ.',
  'RECEIVABLE_RECONCILIATION_REQUIRED'=>'Công nợ chưa khớp chứng từ; cần kiểm tra.',
  _=>e.message};
 bool has(String permission,{bool warehouse=false})=>widget.session.grants.any((g)=>
  g.permission==permission&&g.branchId==widget.branchId&&
  (!warehouse||g.warehouseId==widget.warehouseId));
 bool get reconciler=>has('delivery.reconcile')&&has('orders.read')&&has('inventory.read',warehouse:true);
 bool get accountant=>has('finance.payments.record')&&has('orders.read')&&has('inventory.read',warehouse:true);
 // A permission alone does not mean this actor drives the selected trip.
 bool get driver=>execution?['assignedDriver']==true&&
  has('delivery.execute')&&has('inventory.read',warehouse:true);
 bool get warehouseStaff=>has('delivery.update')&&has('inventory.post',warehouse:true);
 bool get collector=>has('delivery.cod.handover')&&has('finance.payments.record')&&
  has('inventory.read',warehouse:true);
 @override void initState(){super.initState();_load();}
 @override void didUpdateWidget(covariant TripExecutionPanel old){
  super.didUpdateWidget(old);
  if(old.tripId!=widget.tripId||old.branchId!=widget.branchId||
   old.warehouseId!=widget.warehouseId||old.session.actorId!=widget.session.actorId||
   old.session.token!=widget.session.token){execution=null;pending=false;_load();}
 }
 Future<void> _load()async{
  final current=++epoch;
  if(mounted)setState((){loading=true;error=null;});
  try{
   final saved=await widget.client.hasDeliveryExecutionPending(widget.session,
    branchId:widget.branchId,warehouseId:widget.warehouseId,tripId:widget.tripId);
   if(mounted&&epoch==current)setState(()=>pending=saved);
  }catch(_){
   if(mounted&&epoch==current)setState((){pending=false;
    error='Không đọc được lệnh chờ trên thiết bị. Chưa thể đối soát.';});
  }
  try{
   final data=await widget.client.deliveryExecutionRead(widget.session,
    branchId:widget.branchId,warehouseId:widget.warehouseId,tripId:widget.tripId);
   if(mounted&&epoch==current)setState((){execution=data;loading=false;});
  }on ErpApiError catch(e){
   if(mounted&&epoch==current)setState((){loading=false;
    error=e.status==503?'Chức năng thực thi chuyến chưa được kích hoạt.':e.message;});
  }catch(_){
   if(mounted&&epoch==current)setState((){loading=false;
    error='Không tải được kết quả giao. Kiểm tra kết nối rồi tải lại.';});
  }
 }
 Future<void> _write(String action,Map<String,dynamic> payload,int revision)async{
  if(busy||pending)return;
  setState((){busy=true;error=null;});
  try{
   await widget.client.deliveryExecutionWrite(widget.session,action,{
    'branchId':widget.branchId,'warehouseId':widget.warehouseId,
    'tripId':widget.tripId,...payload},revision);
   if(!mounted)return;
   ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
    content:Text('Đã ghi nhận trên hệ thống.'),duration:Duration(seconds:2)));
   await _load();
  }on ErpApiError catch(e){
   if(mounted)setState(()=>error=e.status==504||e.status==503?
    'Chưa rõ kết quả ghi nhận. Tải lại dữ liệu để đối chiếu rồi mới thử lại.':
    message(e));
  }catch(_){
   if(mounted)setState(()=>error=
    'Chưa có xác nhận từ máy chủ. Tải lại điểm giao trước khi thử lại.');
  }finally{
   try{
    final saved=await widget.client.hasDeliveryExecutionPending(widget.session,
     branchId:widget.branchId,warehouseId:widget.warehouseId,tripId:widget.tripId);
    if(mounted)setState(()=>pending=saved);
   }catch(_){/* Original pending intent stays on disk for explicit retry. */}
   if(mounted)setState(()=>busy=false);
  }
 }
 Future<void> _retryPending()async{
  if(busy)return;
  setState((){busy=true;error=null;});
  try{
   await widget.client.retryDeliveryExecutionPending(widget.session,
    branchId:widget.branchId,warehouseId:widget.warehouseId,tripId:widget.tripId);
   if(!mounted)return;
   ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
    content:Text('Đã xác nhận lệnh chờ trên máy chủ.')));
   await _load();
  }on ErpApiError catch(e){
   if(mounted)setState(()=>error=e.status==424?
    'Chưa xác minh được lần ghi trước. Giữ lệnh gốc và thử đối soát lại khi có mạng.':
    message(e));
  }catch(_){
   if(mounted)setState(()=>error=
    'Mất kết nối khi đối soát. Không tạo lệnh mới, lệnh cũ vẫn được giữ.');
  }finally{
   try{
    final saved=await widget.client.hasDeliveryExecutionPending(widget.session,
     branchId:widget.branchId,warehouseId:widget.warehouseId,tripId:widget.tripId);
    if(mounted)setState(()=>pending=saved);
   }catch(_){/* Do not claim a lost command was completed. */}
   if(mounted)setState(()=>busy=false);
  }
 }
 String _stamp(DateTime dt)=>formatTripRescheduleTimestamp(dt);
 List<Map<String,dynamic>> available(Map<String,dynamic> stop){
  final lines=(stop['lines'] as List?)??[];
  return lines.map((x)=>Map<String,dynamic>.from(x as Map))
   .where((x){
    final s=x['onVehicleBase']?.toString()??'0';
    return RegExp(r'^[0-9]+(?:\.[0-9]+)?$').hasMatch(s)&&
     s.replaceAll(RegExp(r'[0.]'),'').isNotEmpty;
   }).toList();
 }
 Future<void> _attempt(Map<String,dynamic> stop)async{
  final lines=available(stop);if(lines.isEmpty)return;
  String result='DELIVERED_FULL',reason='CUSTOMER_ABSENT';
  DateTime next=DateTime.now().add(const Duration(days:1));
  final values=[for(final _ in lines)'0'];
  final payload=await showModalBottomSheet<Map<String,dynamic>>(context:context,
    isScrollControlled:true,showDragHandle:true,builder:(sheetContext)=>
    StatefulBuilder(builder:(sheetContext,refresh)=>Padding(
     padding:EdgeInsets.fromLTRB(16,4,16,
      MediaQuery.viewInsetsOf(sheetContext).bottom+16),
     child:SingleChildScrollView(child:Column(
      mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.stretch,
      children:[
       Text('Kết quả giao · ${stop['documentNo']}',
        style:Theme.of(sheetContext).textTheme.titleMedium),
       const SizedBox(height:12),
       DropdownButtonFormField<String>(
        initialValue:result,decoration:const InputDecoration(
         labelText:'Kết quả thực tế',isDense:true),
        items:const [
         DropdownMenuItem(value:'DELIVERED_FULL',child:Text('Giao đủ hàng xuất')),
         DropdownMenuItem(value:'DELIVERED_PARTIAL',child:Text('Giao một phần')),
         DropdownMenuItem(value:'FAILED',child:Text('Giao thất bại')),
         DropdownMenuItem(value:'RESCHEDULED',child:Text('Hẹn giao lại')),
        ],
        onChanged:(v)=>refresh(()=>result=v??result)),
       if(result=='DELIVERED_PARTIAL')...[
        const SizedBox(height:10),
        for(int i=0;i<lines.length;i++)Padding(
         padding:const EdgeInsets.only(bottom:8),
         child:TextFormField(initialValue:erpGroupedDecimalText(values[i]),onChanged:(v)=>values[i]=v,
          keyboardType:const TextInputType.numberWithOptions(decimal:true),
          inputFormatters:const [
           ErpGroupedNumberFormatter(maxIntegerDigits:18,maxFractionDigits:6)],
          decoration:InputDecoration(isDense:true,
           labelText:'${lines[i]['productName']} · ${lines[i]['baseUnit']}',
           helperText:'Còn trên xe: ${lines[i]['onVehicleBase']}'))),
       ],
       if(result=='FAILED'||result=='RESCHEDULED')...[
        const SizedBox(height:10),
        DropdownButtonFormField<String>(initialValue:reason,
         isExpanded:true,decoration:const InputDecoration(labelText:'Lý do'),
         items:const [
          DropdownMenuItem(value:'CUSTOMER_ABSENT',child:Text('Không gặp khách')),
          DropdownMenuItem(value:'CUSTOMER_REFUSED',child:Text('Khách không nhận')),
          DropdownMenuItem(value:'ADDRESS_ERROR',child:Text('Sai địa chỉ')),
          DropdownMenuItem(value:'REQUESTED_NEW_TIME',child:Text('Khách hẹn giờ khác')),
          DropdownMenuItem(value:'OTHER',child:Text('Lý do khác')),
         ],onChanged:(v)=>refresh(()=>reason=v??reason)),
       ],
       if(result=='RESCHEDULED')TextButton.icon(
        icon:const Icon(Icons.event),
        label:Text('Ngày giao lại: ${next.day}/${next.month}/${next.year}'),
        onPressed:()async{
         final date=await showDatePicker(context:sheetContext,
          firstDate:DateTime.now().add(const Duration(days:1)),
          lastDate:DateTime.now().add(const Duration(days:365)),
          initialDate:next);
         if(date!=null)refresh(()=>next=DateTime(date.year,date.month,date.day,12));
        }),
       const SizedBox(height:12),
       FilledButton(onPressed:blocked?null:(){
        Navigator.of(sheetContext).pop(<String,dynamic>{
         'orderId':stop['orderId'],'result':result,
         if(result=='DELIVERED_PARTIAL')'lines':[
          for(int i=0;i<lines.length;i++){
           'dispatchId':lines[i]['dispatchId'],
           'sourceLine':lines[i]['sourceLine'],
           'deliveredBase':erpNumberCanonical(values[i])
          }],
         if(result=='FAILED'||result=='RESCHEDULED')'reasonCode':reason,
         if(result=='RESCHEDULED')'rescheduledFor':_stamp(next)
        });
       },child:const Text('Xác nhận kết quả giao')),
      ]))),
    ));
   if(payload!=null)await _write('attempt',payload,stop['revision'] as int);
 }
 Future<void> _returnGoods(Map<String,dynamic> stop)async{
  final lines=available(stop);if(lines.isEmpty)return;
  var reason='';
  final values=[for(final _ in lines)'0'];
  final payload=await showModalBottomSheet<Map<String,dynamic>>(
    context:context,isScrollControlled:true,showDragHandle:true,
    builder:(sheetContext)=>Padding(
     padding:EdgeInsets.fromLTRB(16,4,16,MediaQuery.viewInsetsOf(sheetContext).bottom+16),
     child:SingleChildScrollView(child:Column(
      mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.stretch,
      children:[
       Text('Nhập trả hàng chưa giao · ${stop['documentNo']}',
        style:Theme.of(sheetContext).textTheme.titleMedium),
       const SizedBox(height:10),
       for(int i=0;i<lines.length;i++)TextFormField(
        initialValue:erpGroupedDecimalText(values[i]),onChanged:(v)=>values[i]=v,keyboardType:const TextInputType.numberWithOptions(decimal:true),
          inputFormatters:const [
           ErpGroupedNumberFormatter(maxIntegerDigits:18,maxFractionDigits:6)],
        decoration:InputDecoration(isDense:true,
         labelText:'${lines[i]['productName']} · ${lines[i]['baseUnit']}',
         helperText:'Còn trên xe: ${lines[i]['onVehicleBase']}')),
       const SizedBox(height:8),
       TextFormField(onChanged:(v)=>reason=v,decoration:const InputDecoration(
        isDense:true,labelText:'Lý do nhập trả')),
       const SizedBox(height:12),
       FilledButton(onPressed:()=>Navigator.of(sheetContext).pop({
        'orderId':stop['orderId'],'reason':reason.trim(),
        'lines':[for(int i=0;i<lines.length;i++)
         if(erpNumberCanonical(values[i])!='0'&&erpNumberCanonical(values[i])!='0.000000')
          {'dispatchId':lines[i]['dispatchId'],
           'sourceLine':lines[i]['sourceLine'],
           'quantityBase':erpNumberCanonical(values[i])}]
       }),child:const Text('Xác nhận đã nhập trả kho'))
      ]))),
   );
   if(payload!=null)await _write('return',payload,stop['revision'] as int);
 }
 Future<void> _collect(Map<String,dynamic> stop)async{
  var amount=erpGroupedDecimalText(stop['remaining']??'0');
  String method='CASH';
  final payload=await showModalBottomSheet<Map<String,dynamic>>(
    context:context,isScrollControlled:true,showDragHandle:true,
    builder:(sheetContext)=>StatefulBuilder(builder:(sheetContext,refresh)=>
     Padding(padding:EdgeInsets.fromLTRB(16,8,16,MediaQuery.viewInsetsOf(sheetContext).bottom+16),
     child:SingleChildScrollView(child:Column(
      mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.stretch,
      children:[
       Text('Thu tiền · ${stop['documentNo']}',style:Theme.of(sheetContext).textTheme.titleMedium),
       Text('Còn phải thu: ${stop['remaining']} đ'),
       const SizedBox(height:12),
       TextFormField(initialValue:amount,onChanged:(v)=>amount=v,
        keyboardType:TextInputType.number,
        inputFormatters:const [
          ErpGroupedNumberFormatter(maxIntegerDigits:16,maxFractionDigits:0)],
        decoration:const InputDecoration(labelText:'Tiền thực nhận (0 = ghi nợ)',isDense:true)),
       const SizedBox(height:8),
       DropdownButtonFormField<String>(initialValue:method,
        decoration:const InputDecoration(labelText:'Phương thức',isDense:true),
        items:const [
         DropdownMenuItem(value:'CASH',child:Text('Tiền mặt')),
         DropdownMenuItem(value:'BANK_TRANSFER',child:Text('Chuyển khoản')),
        ],onChanged:(v)=>refresh(()=>method=v??method)),
       const SizedBox(height:12),
       FilledButton(onPressed:()=>Navigator.of(sheetContext).pop({
        'orderId':stop['orderId'],'amount':erpNumberCanonical(amount),'method':method}),
        child:const Text('Ghi nhận thực thu')),
      ]))),
    ));
   if(payload!=null)await _write(execution?['status']=='COMPLETED'?'settle':'collect',
    payload,stop['revision'] as int);
 }
 Future<void> _complete()async{
  final token=execution?['reconciliationToken'];
  if(token is! String||busy||pending)return;
  final confirmed=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(
   title:const Text('Hoàn thành chuyến'),
   content:const Text('Chốt đối soát hàng giao, hàng trả và COD. '
    'Công nợ chưa thu vẫn giữ nguyên; kế toán có thể thu tiếp sau đó.'),
   actions:[TextButton(onPressed:()=>Navigator.of(ctx).pop(false),child:const Text('Hủy')),
    FilledButton(onPressed:()=>Navigator.of(ctx).pop(true),child:const Text('Hoàn thành'))]));
  if(confirmed==true&&mounted)await _write('complete',{'reconciliationToken':token},
   execution?['revision'] as int? ??0);
 }
 Future<void> _handover()async{
  final collections=(execution?['collections'] as List?)??[];
  final selected=<Map<String,dynamic>>[];
  for(final x in collections){
   final row=Map<String,dynamic>.from(x as Map);
   final amount=BigInt.tryParse(row['amount']?.toString()??'0')??BigInt.zero;
   final handed=BigInt.tryParse(row['handed']?.toString()??'0')??BigInt.zero;
   if(amount>handed)selected.add({'collectionId':row['id'],
    'maximum':(amount-handed).toString(),'amount':'0'});
  }
  if(selected.isEmpty)return;
  String? invalid;
  final confirmed=await showDialog<bool>(context:context,builder:(dialogContext)=>
   StatefulBuilder(builder:(ctx,refresh)=>AlertDialog(
    title:const Text('Nhận bàn giao COD'),
    content:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,children:[
     const Text('Nhập đúng tiền mặt công ty thực nhận. Phần chưa nộp vẫn do tài xế giữ.'),
     for(int i=0;i<selected.length;i++)Padding(padding:const EdgeInsets.only(top:12),
      child:TextFormField(initialValue:'0',keyboardType:TextInputType.number,
       inputFormatters:const [ErpGroupedNumberFormatter(maxIntegerDigits:16,maxFractionDigits:0)],
       decoration:InputDecoration(isDense:true,labelText:'Phiếu thu ${i+1}',
        helperText:'Chưa nộp: ${erpGroupedVndText(selected[i]['maximum'])}'),
       onChanged:(v)=>selected[i]['amount']=erpNumberCanonical(v))),
     if(invalid!=null)Text(invalid!,style:TextStyle(color:Theme.of(ctx).colorScheme.error))
    ])),actions:[
     TextButton(onPressed:()=>Navigator.of(ctx).pop(false),child:const Text('Hủy')),
     FilledButton(onPressed:(){
      var total=BigInt.zero;
      for(final row in selected){
       final v=BigInt.tryParse(row['amount'] as String);
       if(v==null||v<BigInt.zero||v>BigInt.parse(row['maximum'] as String)){
        refresh(()=>invalid='Số tiền không hợp lệ hoặc vượt tiền chưa nộp.');return;
       }
       total+=v;
      }
      if(total<=BigInt.zero){refresh(()=>invalid='Chưa nhập tiền thực nhận.');return;}
      Navigator.of(ctx).pop(true);
     },child:const Text('Xác nhận thực nhận')),
    ])));
  if(confirmed==true&&mounted)await _write('handover',{'collectionLines':[
   for(final row in selected)if(BigInt.parse(row['amount'] as String)>BigInt.zero)
    {'collectionId':row['collectionId'],'amount':row['amount']}]},
   execution?['revision'] as int? ??0);
 }
 @override Widget build(BuildContext context){
  final data=execution;
  final reconciliation=data?['reconciliation'] as Map?;
  final completed=data?['status']=='COMPLETED';
  return Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
   const Divider(),
   Wrap(alignment:WrapAlignment.spaceBetween,crossAxisAlignment:WrapCrossAlignment.center,
    spacing:8,runSpacing:8,children:[
     const Text('Thực thi giao hàng',style:TextStyle(fontWeight:FontWeight.w800,fontSize:16)),
     TextButton.icon(onPressed:busy||loading?null:_load,
      icon:const Icon(Icons.refresh,size:18),label:const Text('Đối chiếu')),
     if(pending)OutlinedButton.icon(
      key:const ValueKey('trip-execution-retry-pending'),
      onPressed:busy||loading?null:_retryPending,
      icon:const Icon(Icons.sync_problem_outlined,size:18),
      label:const Text('Thử lại lệnh chờ')),
   ]),
   if(error!=null)Padding(padding:const EdgeInsets.symmetric(vertical:8),
    child:Text(error!,style:TextStyle(color:Theme.of(context).colorScheme.error))),
   if(loading)const Padding(padding:EdgeInsets.all(20),child:Center(child:CircularProgressIndicator())),
   if(!loading&&data!=null)...[
    Wrap(spacing:8,runSpacing:8,children:[
     Text(tripExecutionStatusLabel(data['status'])),
     if(data['status']=='LOCKED'&&driver)
      FilledButton.icon(key:const ValueKey('trip-accept'),onPressed:blocked?null:()=>
       _write('accept',{},data['revision'] as int),icon:const Icon(Icons.assignment_turned_in_outlined),
       label:const Text('Nhận chuyến')),
     if(data['status']=='ACCEPTED'&&driver)
      FilledButton.icon(key:const ValueKey('trip-depart'),onPressed:blocked?null:()=>
       _write('start',{},data['revision'] as int),
       icon:const Icon(Icons.local_shipping_outlined),label:const Text('Xuất phát')),
     if(data['status']=='DEPARTED'&&collector)
      OutlinedButton.icon(key:const ValueKey('trip-cod-handover'),
       onPressed:blocked?null:_handover,icon:const Icon(Icons.payments_outlined),
       label:const Text('Bàn giao COD')),
    ]),
    if(reconciliation!=null)Padding(padding:const EdgeInsets.symmetric(vertical:8),
     child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
      Wrap(spacing:12,runSpacing:6,children:[
       Text('Hàng trên xe: ${reconciliation['remainingSourceCount']} dòng'),
       Text('COD chưa nộp: ${erpGroupedVndText(reconciliation['cashOnHand'])}'),
       Text('Công nợ còn: ${erpGroupedVndText(reconciliation['outstandingReceivable'])}'),
      ]),
      if(reconciliation['receivablesReconciled']==false)
       const Text('Công nợ chưa khớp chứng từ; cần kiểm tra trước khi chốt chuyến.'),
      Wrap(spacing:8,runSpacing:8,children:[
       if(!completed&&data['status']=='DEPARTED'&&reconciler)
        FilledButton.icon(key:const ValueKey('trip-complete'),
         onPressed:blocked||reconciliation['canComplete']!=true?null:_complete,
         icon:const Icon(Icons.task_alt),label:const Text('Hoàn thành chuyến')),
       if(erpSalesWebPrintSupported)
        OutlinedButton.icon(onPressed:blocked?null:()=>erpOpenSalesPrint(buildTripExecutionPrint(data)),
         icon:const Icon(Icons.print_outlined),label:const Text('In đối soát')),
      ]),
     ])),
    if(data['status']=='DEPARTED'||completed)
     for(final item in (data['stops'] as List? ?? []))
      Builder(builder:(context){
       final stop=Map<String,dynamic>.from(item as Map),left=available(stop);
       final attempts=(stop['attempts'] as List?)??[];
       final last=attempts.isEmpty?null:attempts.last as Map;
       return Card(margin:const EdgeInsets.symmetric(vertical:4),
        child:ExpansionTile(key:ValueKey('exec-stop-${stop['orderId']}'),
         title:Text('${stop['sequenceNo']}. ${stop['customerName']}',
          maxLines:1,overflow:TextOverflow.ellipsis,
          style:const TextStyle(fontWeight:FontWeight.w700)),
         subtitle:Text('${stop['documentNo']} · Nợ: ${stop['remaining']} đ',
          maxLines:1,overflow:TextOverflow.ellipsis),
         children:[Padding(padding:const EdgeInsets.fromLTRB(12,0,12,12),
          child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
           Text(stop['deliveryAddress']?.toString()??''),
           const SizedBox(height:8),
           for(final x in (stop['lines'] as List? ?? []))
            Padding(padding:const EdgeInsets.symmetric(vertical:3),
             child:Text('${(x as Map)['productName']}: xuất ${x['issuedBase']} · giao ${x['deliveredBase']} · trả ${x['returnedBase']} · trên xe ${x['onVehicleBase']} ${x['baseUnit']}',
              style:const TextStyle(fontSize:12))),
           if(last!=null)Text('Lần giao gần nhất: ${deliveryAttemptStatusLabel(last['result'])}',
            style:const TextStyle(fontSize:12,fontWeight:FontWeight.w600)),
           const SizedBox(height:8),
           Wrap(spacing:7,runSpacing:7,children:[
            if(!completed&&driver&&left.isNotEmpty)
             FilledButton.icon(onPressed:blocked?null:()=>_attempt(stop),
              icon:const Icon(Icons.fact_check_outlined),
              label:const Text('Xác nhận giao')),
            if(!completed&&warehouseStaff&&left.isNotEmpty)
             OutlinedButton.icon(onPressed:blocked?null:()=>_returnGoods(stop),
              icon:const Icon(Icons.assignment_return_outlined),
              label:const Text('Nhập trả')),
            if(((completed&&accountant)||(!completed&&driver))&&
             (BigInt.tryParse(stop['remaining']?.toString()??'0')??BigInt.zero)>BigInt.zero)
             OutlinedButton.icon(onPressed:blocked?null:()=>_collect(stop),
              icon:const Icon(Icons.payments_outlined),
              label:Text(completed?'Thu tiếp':'Thu COD')),
           ]),
          ]))]));
      }),
   ],
  ]);
 }
}
