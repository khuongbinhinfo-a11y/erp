import 'dart:convert';
import 'package:material_ui/material_ui.dart';
import 'erp_toast.dart';
import 'identity_client.dart';
import 'stock_scope_setup.dart';

/// Admin directory. Names shown first; technical codes stay immutable to protect documents.
class OrgDirectoryWorkspace extends StatefulWidget {
 final ErpIdentityClient client;
 final IdentitySession session;
 final Future<void> Function()? onScopesChanged;
 final bool policyOnly;
 const OrgDirectoryWorkspace({super.key,required this.client,required this.session,this.onScopesChanged,this.policyOnly=false});
 @override State<OrgDirectoryWorkspace> createState()=>_OrgDirectoryWorkspaceState();
}
class _OrgDirectoryWorkspaceState extends State<OrgDirectoryWorkspace>{
 IdentityScopes? directory;
 Map<String,dynamic>? organization;
 int _loadGeneration=0;
 String? error;
 bool busy=false,loading=false;
 String statusFilter='all';
 bool scopeVisible(IdentityScope x)=>statusFilter=='all'||
  (statusFilter=='active'?x.active:!x.active);
 final Map<String,String> keys={};
 @override void initState(){super.initState();load();}
 String accessStamp(IdentitySession session){
  final grants=session.grants.map((g)=>[
    g.roleId,g.permission,g.branchId??'',g.warehouseId??''].join('/')).toList()..sort();
  return [session.actorId,session.installationId,session.token,...grants].join('|');
 }
 @override void didUpdateWidget(covariant OrgDirectoryWorkspace old){
  super.didUpdateWidget(old);
  if(accessStamp(old.session)!=accessStamp(widget.session)||
     old.client!=widget.client||old.policyOnly!=widget.policyOnly){
    // Never allow stale async results to cross a session or scope switch.
    _loadGeneration++;
    directory=null;organization=null;error=null;keys.clear();
    load();
  }
 }
 String _fingerprint(String action,Object payload,int revision)=>
   '$action:$revision:${jsonEncode(payload)}';
 String requestKey(String action,Object payload,{int revision=0})=>
   keys.putIfAbsent(_fingerprint(action,payload,revision),
     ()=> 'org-${DateTime.now().microsecondsSinceEpoch}-${keys.length}');
 void acknowledgeKey(String action,Object payload,{int revision=0})=>
   keys.remove(_fingerprint(action,payload,revision));
 void notice(String message,{bool bad=false}){
  if(mounted)ErpToast.show(context,message,isError:bad);
 }
 Future<void> load()async{
  if(!mounted)return;
  final generation=++_loadGeneration;
  final client=widget.client,token=widget.session.token,policyOnly=widget.policyOnly;
  bool current()=>mounted&&generation==_loadGeneration&&
    widget.session.token==token&&widget.policyOnly==policyOnly;
  setState(()=>loading=true);
  try{
   final result=policyOnly
     ?await client.policyScopes(token)
     :await client.scopes(token);
   final company=policyOnly?null:await client.organization(token);
   if(current())setState((){directory=result;organization=company;error=null;});
  }on ErpApiError catch(e){if(current())setState(()=>error=e.message);}
  catch(_){if(current())setState(()=>error='Không tải được dữ liệu tổ chức.');}
  finally{if(current())setState(()=>loading=false);}
 }
 Future<({String code,String name})?> inputDialog(String title)async{
  final code=TextEditingController(),name=TextEditingController();
  try{
   final route=DialogRoute<({String code,String name})>(context:context,
    builder:(dialog)=>AlertDialog(title:Text(title),
     content:SizedBox(width:420,child:Column(mainAxisSize:MainAxisSize.min,children:[
      TextField(controller:code,textCapitalization:TextCapitalization.characters,
       decoration:const InputDecoration(labelText:'Mã nội bộ',hintText:'CN02 hoặc KHO02')),
      const SizedBox(height:10),
      TextField(controller:name,decoration:const InputDecoration(labelText:'Tên hiển thị tiếng Việt')),
      const SizedBox(height:8),
      const Text('Mã liên kết chứng từ; không đổi mã sau khi tạo.',style:TextStyle(fontSize:12)),
     ])),
     actions:[TextButton(onPressed:()=>Navigator.pop(dialog),child:const Text('Hủy')),
      FilledButton(onPressed:()=>Navigator.pop(dialog,
       (code:code.text.trim().toUpperCase(),name:name.text.trim())),
       child:const Text('Tạo'))]));
   final result=await Navigator.of(context,rootNavigator:true).push(route);
   await route.completed;
   return result;
  }finally{code.dispose();name.dispose();}
 }
 bool valid(({String code,String name}) input)=>
  RegExp(r'^[A-Z0-9][A-Z0-9_-]{0,63}$').hasMatch(input.code)&&
  input.name.isNotEmpty&&input.name.length<=160;
 Future<void> createBranch()async{
  final values=await inputDialog('Thêm chi nhánh');
  if(values==null||!mounted)return;
  if(!valid(values)){notice('Mã hoặc tên chi nhánh không hợp lệ.',bad:true);return;}
  final p={'code':values.code,'name':values.name};
  setState(()=>busy=true);
  try{
   await widget.client.createOrgBranch(widget.session.token,
     code:values.code,name:values.name,key:requestKey('branch',p));
   acknowledgeKey('branch',p);
   notice('Đã tạo chi nhánh. Quyền quản trị phạm vi mới đã gán cho quản trị viên chính.');
   await load();
   await widget.onScopesChanged?.call();
  }on ErpApiError catch(e){notice(e.message,bad:true);await load();}
  catch(_){notice('Không xác minh được lệnh tạo chi nhánh; kiểm tra danh sách trước khi thử lại.',bad:true);await load();}
  finally{if(mounted)setState(()=>busy=false);}
 }
 Future<void> createWarehouse()async{
  final branches=(directory?.branches??[]).where((b)=>b.active).toList();
  if(branches.isEmpty){notice('Cần chi nhánh đang hoạt động trước.',bad:true);return;}
  String selected=branches.first.id;
  final branchId=await showDialog<String>(context:context,
   builder:(dialog)=>StatefulBuilder(builder:(ctx,refresh)=>AlertDialog(
    title:const Text('Kho thuộc chi nhánh nào?'),
    content:SizedBox(width:420,child:DropdownButtonFormField<String>(
     initialValue:selected,isExpanded:true,
     decoration:const InputDecoration(labelText:'Chi nhánh quản lý'),
     items:branches.map((b)=>DropdownMenuItem(value:b.id,child:Text(b.name,
      overflow:TextOverflow.ellipsis))).toList(),
     onChanged:(v)=>refresh(()=>selected=v??selected))),
    actions:[TextButton(onPressed:()=>Navigator.pop(dialog),child:const Text('Hủy')),
     FilledButton(onPressed:()=>Navigator.pop(dialog,selected),child:const Text('Tiếp tục'))])));
  if(branchId==null||!mounted)return;
  final values=await inputDialog('Thêm kho');
  if(values==null||!mounted)return;
  if(!valid(values)){notice('Mã hoặc tên kho không hợp lệ.',bad:true);return;}
  final p={'branchId':branchId,'code':values.code,'name':values.name};
  setState(()=>busy=true);
  try{
   await widget.client.createOrgWarehouse(widget.session.token,
    branchId:branchId,code:values.code,name:values.name,key:requestKey('warehouse',p));
   acknowledgeKey('warehouse',p);
   notice('Đã tạo kho. Mặc định không cho xuất âm; lô/vị trí tùy chọn theo sản phẩm.');
   await load();
   await widget.onScopesChanged?.call();
  }on ErpApiError catch(e){notice(e.message,bad:true);await load();}
  catch(_){notice('Không xác minh được lệnh tạo kho; kiểm tra danh sách trước khi thử lại.',bad:true);await load();}
  finally{if(mounted)setState(()=>busy=false);}
 }
 Future<IdentitySession?> latestSession()async{
  try{return await widget.client.restore(widget.session.token);}
  on ErpApiError catch(e){notice(e.message,bad:true);return null;}
 }

 Future<void> editCompany()async{
  final current=organization;
  if(current==null||busy)return;
  final revision=(current['revision'] as num?)?.toInt()??0;
  final name=TextEditingController(text:current['displayName']?.toString()??'');
  try{
   final value=await showDialog<String>(context:context,
    builder:(dialog)=>AlertDialog(
     title:const Text('Sửa tên doanh nghiệp'),
     content:SizedBox(width:400,child:TextField(
      controller:name,maxLength:160,
      decoration:const InputDecoration(labelText:'Tên hiển thị'))),
     actions:[TextButton(onPressed:()=>Navigator.pop(dialog),child:const Text('Hủy')),
      FilledButton(onPressed:()=>Navigator.pop(dialog,name.text.trim()),
       child:const Text('Lưu'))]));
   if(value==null||!mounted)return;
   if(value.isEmpty){notice('Tên doanh nghiệp không được để trống.',bad:true);return;}
   final payload={'displayName':value};
   setState(()=>busy=true);
   try{
    await widget.client.updateOrganization(widget.session.token,
     displayName:value,revision:revision,
     key:requestKey('org-display',payload,revision:revision));
    acknowledgeKey('org-display',payload,revision:revision);
    notice('Đã lưu tên doanh nghiệp.');await load();
   }on ErpApiError catch(e){notice(e.message,bad:true);await load();}
   catch(_){notice('Chưa xác nhận kết quả. Hãy tải lại trước khi thử.',bad:true);await load();}
   finally{if(mounted)setState(()=>busy=false);}
  }finally{name.dispose();}
 }
 Future<void> editScope(IdentityScope scope,{required bool warehouse})async{
  if(busy)return;
  final name=TextEditingController(text:scope.name);
  var active=scope.active;
  try{
   final changed=await showDialog<Map<String,dynamic>>(context:context,
    builder:(dialog)=>StatefulBuilder(builder:(ctx,refresh)=>AlertDialog(
     title:Text(warehouse?'Sửa kho':'Sửa chi nhánh'),
     content:SizedBox(width:430,child:Column(mainAxisSize:MainAxisSize.min,children:[
      Text('Mã nội bộ: ${scope.code}. Không đổi mã để giữ chứng từ cũ.',
       style:const TextStyle(fontSize:12)),
      const SizedBox(height:8),
      TextField(controller:name,maxLength:160,
       decoration:const InputDecoration(labelText:'Tên hiển thị')),
      SwitchListTile(contentPadding:EdgeInsets.zero,
       title:const Text('Đang hoạt động'),value:active,
       onChanged:(v)=>refresh(()=>active=v)),
      const Text('Ngừng hoạt động không xóa lịch sử. Kho còn tồn hoặc chuyến chưa kết thúc phải xử lý trước.',
       style:TextStyle(fontSize:12)),
     ])),
     actions:[
      TextButton(onPressed:()=>Navigator.pop(dialog),child:const Text('Hủy')),
      FilledButton(onPressed:()=>Navigator.pop(dialog,{
       'name':name.text.trim(),'active':active}),child:const Text('Lưu')),
     ])));
   if(changed==null||!mounted)return;
   if((changed['name'] as String).isEmpty){
    notice('Tên không được để trống.',bad:true);return;
   }
   final kind=warehouse?'warehouses':'branches';
   final action='directory/$kind/${scope.id}';
   setState(()=>busy=true);
   try{
    await widget.client.updateOrgDirectory(widget.session.token,
     kind:kind,id:scope.id,revision:scope.revision,fields:changed,
     key:requestKey(action,changed,revision:scope.revision));
    acknowledgeKey(action,changed,revision:scope.revision);
    notice('Đã cập nhật trên máy chủ.');await load();
    await widget.onScopesChanged?.call();
   }on ErpApiError catch(e){notice(e.message,bad:true);await load();}
   catch(_){notice('Chưa xác nhận kết quả. Tải lại danh sách trước khi thử.',bad:true);await load();}
   finally{if(mounted)setState(()=>busy=false);}
  }finally{name.dispose();}
 }
 Future<void> policy(IdentityScope warehouse)async{
  final b=warehouse.branchId;
  if(b==null)return;
  final session=await latestSession();
  if(session==null||!mounted)return;
  final canManage=session.grants.any((g)=>g.permission=='inventory.policy.manage'&&
    g.branchId==b&&g.warehouseId==warehouse.id);
  if(!canManage){notice('Chưa có quyền quản lý chính sách kho này. Hãy kiểm tra phân quyền.',bad:true);return;}
  try{
   final response=await widget.client.inventoryGuardPolicy(session.token,
    branchId:b,warehouseId:warehouse.id);
   if(!mounted)return;
   final current=Map<String,dynamic>.from(response['policy'] as Map);
   String reserve=current['reserveShortageMode']?.toString()??'WARN';
   String negative=current['negativeIssueMode']?.toString()??'BLOCK';
   final values=await showDialog<({String reserve,String negative})>(context:context,
    builder:(dialog)=>StatefulBuilder(builder:(ctx,refresh)=>AlertDialog(
     title:Text('Thiết lập kho · ${warehouse.name}'),
     content:SizedBox(width:460,child:Column(mainAxisSize:MainAxisSize.min,children:[
      DropdownButtonFormField<String>(initialValue:negative,isExpanded:true,
       decoration:const InputDecoration(labelText:'Cho phép xuất vượt tồn'),
       items:const [
        DropdownMenuItem(value:'BLOCK',child:Text('Không cho phép (mặc định)')),
        DropdownMenuItem(value:'WARN',child:Text('Cảnh báo, chưa cho xuất âm')),
        DropdownMenuItem(value:'ALLOW',child:Text('Cho phép xuất âm có kiểm soát')),
       ],onChanged:(v)=>refresh(()=>negative=v??negative)),
      const SizedBox(height:12),
      DropdownButtonFormField<String>(initialValue:reserve,isExpanded:true,
       decoration:const InputDecoration(labelText:'Thiếu tồn khi giữ hàng cho đơn'),
       items:const [
        DropdownMenuItem(value:'WARN',child:Text('Cảnh báo và ghi phần chờ hàng')),
        DropdownMenuItem(value:'ALLOW',child:Text('Cho phép ghi phần thiếu chờ hàng')),
        DropdownMenuItem(value:'BLOCK',child:Text('Chặn giữ hàng khi không đủ')),
       ],onChanged:(v)=>refresh(()=>reserve=v??reserve)),
      const SizedBox(height:10),
      const Text('Xuất âm còn yêu cầu quyền riêng, xác nhận của người xuất và không áp dụng cho hàng theo dõi lô/vị trí.',style:TextStyle(fontSize:12)),
     ])),
     actions:[TextButton(onPressed:()=>Navigator.pop(dialog),child:const Text('Hủy')),
      FilledButton(onPressed:()=>Navigator.pop(dialog,(reserve:reserve,negative:negative)),
       child:const Text('Lưu chính sách'))])));
   if(values==null||!mounted)return;
   setState(()=>busy=true);
   final body={'branchId':b,'warehouseId':warehouse.id,
    'reserveShortageMode':values.reserve,'negativeIssueMode':values.negative};
   final revision=(current['revision'] as num).toInt();
   await widget.client.inventoryAction(session.token,'guard-policy',body,
    key:requestKey('policy',body,revision:revision),revision:revision);
   acknowledgeKey('policy',body,revision:revision);
   notice('Đã lưu chính sách kho trên máy chủ.');
  }on ErpApiError catch(e){notice(e.message,bad:true);}
  catch(_){notice('Chưa xác nhận được kết quả chính sách. Tải lại trước khi thử.',bad:true);}
  finally{if(mounted)setState(()=>busy=false);}
 }
 Future<void> tracking(IdentityScope warehouse)async{
  final b=warehouse.branchId;
  if(b==null)return;
  final session=await latestSession();
  if(session==null||!mounted)return;
  bool can(String p)=>session.grants.any((g)=>g.permission==p&&
    g.branchId==b&&g.warehouseId==warehouse.id);
  if(!can('inventory.policy.manage')){
   notice('Không có quyền quản lý chính sách lô/vị trí.',bad:true);return;
  }
  try{
   await showStockScopeSetup(context:context,client:widget.client,session:session,
     branchId:b,warehouseId:warehouse.id,
     // Stock quantity assignment is intentionally kept in InventoryWorkspace,
     // which persists in-flight intents across navigation to prevent double posting.
     canManagePolicy:true,canAssign:false,
     onSubmit:(action,payload,revision)async{
      await widget.client.inventoryAction(session.token,action,payload,
       key:requestKey('tracking/$action',payload,revision:revision),revision:revision);
      acknowledgeKey('tracking/$action',payload,revision:revision);
      notice('Đã lưu chính sách lô/vị trí cho sản phẩm.');
     });
  }on ErpApiError catch(e){notice(e.message,bad:true);}
  catch(_){notice('Không thiết lập được lô/vị trí.',bad:true);}
 }
 @override Widget build(BuildContext context){
  final branches=directory?.branches??[];
  final warehouses=directory?.warehouses??[];
  return Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
   Text(widget.policyOnly?'Chính sách kho':'Tổ chức · Chi nhánh và Kho',
    style:const TextStyle(fontSize:18,fontWeight:FontWeight.w700)),
   const SizedBox(height:8),
   Text(widget.policyOnly
    ?'Chỉ hiển thị kho có quyền quản lý chính sách. Tồn kho và chứng từ nằm tại Công Ty → Kho.'
    :'Danh mục dùng chung cho vận hành kho. Mã nội bộ không đổi để bảo toàn chứng từ.'),
   const SizedBox(height:12),
   if(!widget.policyOnly&&organization!=null)
    Card(child:ListTile(
     leading:const Icon(Icons.business_outlined),
     title:Text(organization!['displayName']?.toString()??'',
      style:const TextStyle(fontWeight:FontWeight.w700)),
     subtitle:Text('Doanh nghiệp · Mã cài đặt: ${organization!['code']??''}'),
     trailing:IconButton(tooltip:'Sửa tên doanh nghiệp',
      onPressed:busy?null:editCompany,icon:const Icon(Icons.edit_outlined)),
    )),
   Wrap(spacing:10,runSpacing:8,children:[
    if(!widget.policyOnly)FilledButton.icon(onPressed:busy||loading?null:createBranch,
     icon:const Icon(Icons.add_business_outlined),label:const Text('Thêm chi nhánh')),
    if(!widget.policyOnly)FilledButton.icon(onPressed:busy||loading||branches.isEmpty?null:createWarehouse,
     icon:const Icon(Icons.warehouse_outlined),label:const Text('Thêm kho')),
    if(!widget.policyOnly)SizedBox(width:205,child:DropdownButtonFormField<String>(
      isExpanded:true,
      initialValue:statusFilter,
      decoration:const InputDecoration(labelText:'Trạng thái',isDense:true),
      items:const [
        DropdownMenuItem(value:'all',child:Text('Tất cả')),
        DropdownMenuItem(value:'active',child:Text('Đang dùng',overflow:TextOverflow.ellipsis)),
        DropdownMenuItem(value:'inactive',child:Text('Đã ngừng')),
      ],onChanged:(v){if(v!=null)setState(()=>statusFilter=v);},
    )),
    IconButton(onPressed:busy?null:load,tooltip:'Tải lại chi nhánh/kho',
     icon:const Icon(Icons.refresh)),
   ]),
   if(loading)const LinearProgressIndicator(),
   if(error!=null)Padding(padding:const EdgeInsets.only(top:8),
     child:Text(error!,style:const TextStyle(color:Colors.red))),
   const SizedBox(height:16),
   if(!widget.policyOnly)const Text('Danh sách chi nhánh',style:TextStyle(fontWeight:FontWeight.bold)),
   if(!widget.policyOnly)...branches.where(scopeVisible).map((b)=>ListTile(dense:true,leading:const Icon(Icons.business_outlined),
    title:Text(b.name),subtitle:Text('${b.code=='MAIN'?'Chi nhánh mặc định':'Mã: ${b.code}'} · ${b.active?'Hoạt động':'Đã ngừng'}'),
    trailing:IconButton(tooltip:'Sửa / ngừng / mở lại chi nhánh',
     onPressed:busy?null:()=>editScope(b,warehouse:false),icon:const Icon(Icons.edit_outlined)))),
   if(!widget.policyOnly)const Divider(),
   Text(widget.policyOnly?'Kho được cấp quyền':'Kho trực thuộc',
    style:const TextStyle(fontWeight:FontWeight.bold)),
   if(warehouses.isEmpty)const Padding(padding:EdgeInsets.all(12),child:Text('Chưa có kho.')),
   ...warehouses.where((w)=>widget.policyOnly||scopeVisible(w)).map((w){
    final branch=branches.where((b)=>b.id==w.branchId).firstOrNull;
    final canTrack=widget.session.grants.any((g)=>g.permission=='catalog.read'&&g.branchId==w.branchId)
      &&widget.session.grants.any((g)=>g.permission=='inventory.read'&&
        g.branchId==w.branchId&&g.warehouseId==w.id);
    return Padding(padding:const EdgeInsets.symmetric(vertical:4),
     child:Card(child:Padding(padding:const EdgeInsets.all(10),child:Column(
      crossAxisAlignment:CrossAxisAlignment.start,children:[
       Row(children:[Expanded(child:Text(w.name,style:const TextStyle(fontWeight:FontWeight.w700))),
        if(!widget.policyOnly)IconButton(tooltip:'Sửa / ngừng / mở lại kho',
         onPressed:busy?null:()=>editScope(w,warehouse:true),icon:const Icon(Icons.edit_outlined))]),
       Text('${w.code=='MAIN'?'Kho mặc định':'Mã ${w.code}'} · ${branch?.name??"Chi nhánh chưa xác định"} · ${w.active?'Hoạt động':'Đã ngừng'}',
        style:const TextStyle(fontSize:12)),
       const SizedBox(height:6),
       if(widget.policyOnly)Wrap(spacing:8,runSpacing:6,children:[
        OutlinedButton.icon(onPressed:busy?null:()=>policy(w),
         icon:const Icon(Icons.tune_outlined),label:const Text('Xuất âm / giữ hàng')),
        OutlinedButton.icon(onPressed:busy||!canTrack?null:()=>tracking(w),
         icon:const Icon(Icons.layers_outlined),label:const Text('Lô / vị trí theo sản phẩm')),
       ]),
       if(widget.policyOnly&&!canTrack)
         const Text('Lô/vị trí cần thêm quyền xem danh mục và tồn kho của kho này.',
           style:TextStyle(fontSize:12)),
      ]))));
   }),
   const SizedBox(height:12),
   if(widget.policyOnly)const Text('Không dùng lô/vị trí: mở “Lô / vị trí theo sản phẩm” → chọn sản phẩm → “Chính sách yêu cầu lô/vị trí” → bỏ hai dấu bắt buộc. Kho mới mặc định không bắt buộc.',
    style:TextStyle(fontSize:12)),
  ]);
 }
}
