import 'package:flutter/material.dart';
import '../../services/collection_followups.dart';
import '../../services/collection_followup_service.dart';
import '../../services/permission_service.dart';
import '../../services/supabase_service.dart';

class CollectionFollowupScreen extends StatefulWidget {
  const CollectionFollowupScreen({super.key});
  @override
  State<CollectionFollowupScreen> createState() => _CollectionFollowupScreenState();
}

class _CollectionFollowupScreenState extends State<CollectionFollowupScreen> {
  final _service = CollectionFollowupService();
  late Future<CollectionFollowups> _future;
  Object? _actor;
  String? _account;
  String _query = '';
  bool _saving = false;

  @override
  void initState() { super.initState(); _load(); }
  void _load() {
    _actor=PermissionService.currentUser; _account=SupabaseService.user?.id;
    _future=_service.load();
  }
  bool get _sameActor => CollectionFollowupService.canOpen &&
      identical(_actor,PermissionService.currentUser) && _account==SupabaseService.user?.id;
  String _time(DateTime value) => value.toLocal().toIso8601String().substring(0,16).replaceFirst('T',' ');

  Future<void> _edit(CollectionFollowup row) async {
    if (_saving || !_sameActor || !row.canEdit) return;
    String? chosen = row.statusCode;
    final next = await showDialog<String>(context: context,builder:(context)=>
      Directionality(textDirection:TextDirection.rtl,child:StatefulBuilder(builder:(context,rebuild)=>AlertDialog(
        title:Text('متابعة ${row.institutionName}'),
        content:Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.start,children:[
          Text('ممثل المؤسسة: ${row.representativeLabel}'),
          const SizedBox(height:12),
          DropdownButtonFormField<String>(value:chosen,isExpanded:true,
            decoration:const InputDecoration(labelText:'حالة التواصل'),
            items:[for(final entry in CollectionFollowup.statusLabels.entries)
              DropdownMenuItem(value:entry.key,child:Text(entry.value))],
            onChanged:(v)=>rebuild(()=>chosen=v)),
          const SizedBox(height:10),
          const Text('تغيير حالة المتابعة لا يسجّل دفعة ولا يغيّر الدين.',style:TextStyle(fontSize:12)),
        ]),
        actions:[TextButton(onPressed:()=>Navigator.of(context).pop(),child:const Text('إلغاء')),
          FilledButton(onPressed:chosen==null?null:()=>Navigator.of(context).pop(chosen),child:const Text('حفظ الحالة'))],
      ))));
    if (next==null || !mounted || !_sameActor) return;
    setState(()=>_saving=true);
    try {
      await _service.setStatus(row.institutionId,next);
      if (mounted && _sameActor) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('تم حفظ حالة التواصل.')));
    } catch (_) {
      if (mounted && _sameActor) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('تعذّر تأكيد الحفظ. يتم تحديث الحالة للتحقق منها.')));
    } finally {
      if (mounted) setState((){ _saving=false; _load(); });
    }
  }

  @override
  Widget build(BuildContext context)=>Directionality(textDirection:TextDirection.rtl,child:Scaffold(
    appBar:AppBar(title:const Text('متابعة التواصل مع المؤسسات'),actions:[
      IconButton(tooltip:'تحديث المتابعة',onPressed:_saving?null:()=>setState(_load),icon:const Icon(Icons.refresh))]),
    body:FutureBuilder<CollectionFollowups>(future:_future,builder:(context,snapshot){
      if (!_sameActor) return const Center(child:Text('صلاحية المتابعة غير متاحة.'));
      if(snapshot.connectionState!=ConnectionState.done)return const Center(child:CircularProgressIndicator());
      if(snapshot.data?.available!=true)return Center(child:TextButton(onPressed:()=>setState(_load),child:const Text('تعذّر قراءة سجل التواصل. تحقّق من الاتصال وتحديث القاعدة ثم أعد المحاولة.')));
      final results=snapshot.data!.byInstitution.values.where((r)=>'${r.institutionName} ${r.districtName} ${r.representativeLabel} ${r.statusLabel}'.contains(_query.trim())).toList();
      return Column(children:[
        Padding(padding:const EdgeInsets.all(12),child:TextField(
          decoration:const InputDecoration(labelText:'بحث بالمؤسسة أو المقاطعة أو الممثل',prefixIcon:Icon(Icons.search)),
          onChanged:(text)=>setState(()=>_query=text))),
        const Padding(padding:EdgeInsets.symmetric(horizontal:12),child:Text('الممثل المعروض هو المعيّن رسميًا في سجل المنصة. الحالة الحالية مستقلة عن الاشتراكات ولا تعدّ إثبات دفع.')),
        if (_saving) const LinearProgressIndicator(),
        Expanded(child:results.isEmpty?const Center(child:Text('لا توجد مؤسسات مطابقة ضمن الصلاحيات.')):
          ListView.builder(itemCount:results.length,itemBuilder:(context,index){
            final r=results[index];
            return Card(margin:const EdgeInsets.symmetric(horizontal:10,vertical:4),child:ListTile(
              title:Text(r.institutionName),
              subtitle:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
                Text(r.districtName),Text('ممثل المؤسسة: ${r.representativeLabel}'),
                Text('حالة التواصل: ${r.statusLabel}'),
                if(r.updatedAt!=null)Text('آخر تحديث: ${_time(r.updatedAt!)}'),
              ]),
              trailing:r.canEdit?IconButton(tooltip:'تعديل حالة التواصل',onPressed:_saving?null:()=>_edit(r),icon:const Icon(Icons.edit_outlined)):null,
            ));
          })),
      ]);
    }),
  ));
}
