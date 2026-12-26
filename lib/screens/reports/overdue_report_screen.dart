import 'package:flutter/material.dart';

import '../../models/app_role.dart';
import '../../models/district.dart';
import '../../models/institution.dart';
import '../../repositories/district_repository.dart';
import '../../repositories/institution_repository.dart';
import '../../services/export_service.dart';
import '../../services/permission_service.dart';
import '../../services/report_service.dart';
import '../../services/overdue_grouping.dart';
import '../../services/supabase_service.dart';

class OverdueReportScreen extends StatefulWidget {
  const OverdueReportScreen({super.key});
  @override
  State<OverdueReportScreen> createState() => _OverdueReportScreenState();
}

class _OverdueReportScreenState extends State<OverdueReportScreen> {
  final _reportService = ReportService();
  final _exportService = ExportService();
  late Future<GroupedOverdueReport> _future;
  late final Future<List<District>> _districts;
  late final Future<List<Institution>> _institutions;
  DateTime _asOf = DateTime.now();
  int? _districtId, _institutionId;
  Object? _actor;
  String? _account;
  bool _exporting=false;
  String get _date => _asOf.toIso8601String().substring(0,10);
  String _money(double value)=>'${value.toStringAsFixed(0)} MRU';

  @override
  void initState() {
    super.initState();
    _districts=DistrictRepository().getAll();
    _institutions=InstitutionRepository().getAll();
    _load();
  }
  bool _authorized({bool export=false}) {
    final current=PermissionService.currentUser;
    return current!=null && identical(current,_actor) && current.isActive &&
      !current.mustChangePassword && _account==SupabaseService.user?.id &&
      PermissionService.can(Permission.viewReports) &&
      (!export || PermissionService.can(Permission.exportLists));
  }
  void _load(){
    _actor=PermissionService.currentUser;
    _account=SupabaseService.user?.id;
    final actor=_actor, account=_account, asOf=_asOf;
    final district=_districtId,institution=_institutionId;
    _future=() async {
      if(!_authorized()) throw StateError('الحساب غير مخوّل.');
      final rows=await _reportService.overdueReport(
        referenceDate:asOf,districtId:district,institutionId:institution,
      );
      if(!identical(actor,_actor)||account!=_account||!_authorized()) {
        throw StateError('تغيّر الحساب أثناء إعداد الكشف.');
      }
      return GroupedOverdueReport.fromRows(rows,asOf);
    }();
  }
  Future<void> _chooseDate() async {
    final now=DateTime.now();
    final selected=await showDatePicker(context:context,initialDate:_asOf,
      firstDate:now.isBefore(DateTime(2026))?DateTime(now.year):DateTime(2026),lastDate:now);
    if(selected==null||!mounted)return;
    setState((){_asOf=selected;_load();});
  }
  Future<void> _export(GroupedOverdueReport report,{required bool pdf}) async {
    if(_exporting||!_authorized(export:true))return;
    setState(()=>_exporting=true);
    try {
      if(pdf){
        await _exportService.exportGroupedOverduePdf(report);
      }else{
        if(!_authorized(export:true))return;
        await _exportService.exportCsv(fileName:'تقرير_المتأخرات_${report.date}.csv',
          headers:GroupedOverdueReport.detailHeaders,rows:report.detailRows,totalsRow:report.detailTotal);
      }
    }catch(_){
      if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('تعذّر تصدير الكشف. تحقّق من الاتصال والصلاحية ثم أعد المحاولة.')));
    }finally{if(mounted)setState(()=>_exporting=false);}
  }
  Widget _school(OverdueInstitution school) => Card(
    margin:const EdgeInsets.symmetric(horizontal:10,vertical:3),
    child:ExpansionTile(
      key:PageStorageKey('institution-${school.districtId}-${school.id}'),
      title:Text(school.name),
      subtitle:Text('${school.totals.count} منتسبًا · المتبقي ${_money(school.totals.remaining)}'),
      children:[
        for(final row in school.rows)
          ListTile(title:Text(row.member.name),
            subtitle:Text('المستحق ${_money(row.totalDue)} · المسوّى ${_money(row.totalPaid)}'),
            trailing:Text(_money(row.remaining),style:TextStyle(color:Colors.red.shade700,fontWeight:FontWeight.bold))),
        ListTile(title:const Text('إجمالي المؤسسة',style:TextStyle(fontWeight:FontWeight.bold)),
          subtitle:Text('المستحق ${_money(school.totals.due)} · المسوّى ${_money(school.totals.settled)}'),
          trailing:Text(_money(school.totals.remaining))),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar:AppBar(title:const Text('تقرير المتأخرات حسب المؤسسات'),actions:[
      IconButton(onPressed:_exporting?null:()=>setState(_load),icon:const Icon(Icons.refresh),tooltip:'تحديث'),
    ]),
    body:Column(children:[
      Padding(
        padding:const EdgeInsets.fromLTRB(12,4,12,8),
        child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
          OutlinedButton.icon(onPressed:_chooseDate,icon:const Icon(Icons.calendar_today),label:Text('حتى تاريخ $_date')),
          FutureBuilder<List<District>>(future:_districts,builder:(_,snapshot)=>DropdownButtonFormField<int>(
            value:_districtId,isExpanded:true,decoration:const InputDecoration(labelText:'المقاطعة'),
            items:[const DropdownMenuItem<int>(child:Text('كل المقاطعات')),
              for(final d in snapshot.data??const <District>[])DropdownMenuItem<int>(value:d.id,child:Text(d.name,overflow:TextOverflow.ellipsis))],
            onChanged:(id)=>setState((){_districtId=id;_institutionId=null;_load();}),
          )),
          FutureBuilder<List<Institution>>(future:_institutions,builder:(_,snapshot)=>DropdownButtonFormField<int>(
            value:_institutionId,isExpanded:true,decoration:const InputDecoration(labelText:'المؤسسة'),
            items:[const DropdownMenuItem<int>(child:Text('كل المؤسسات')),
              for(final i in (snapshot.data??const <Institution>[]).where((i)=>_districtId==null||i.districtId==_districtId))
                DropdownMenuItem<int>(value:i.id,child:Text(i.name,overflow:TextOverflow.ellipsis))],
            onChanged:(id)=>setState((){_institutionId=id;_load();}),
          )),
        ]),
      ),
      Expanded(child:FutureBuilder<GroupedOverdueReport>(
        future:_future,builder:(context,snapshot){
          if(snapshot.hasError||!_authorized()){
            return Center(child:TextButton(onPressed:()=>setState(_load),child:const Text('تعذّر تحميل الكشف. أعد المحاولة.')));
          }
          if(snapshot.connectionState!=ConnectionState.done||!snapshot.hasData) return const Center(child:CircularProgressIndicator());
          final report=snapshot.data!;
          if(report.districts.isEmpty)return const Center(child:Text('لا توجد متأخرات ضمن هذه التصفية.'));
          return Column(children:[
            Padding(padding:const EdgeInsets.symmetric(horizontal:12,vertical:4),
              child:Row(children:[
                Expanded(child:Text('${report.totals.count} منتسبًا · ${report.institutions.length} مؤسسة · الإجمالي ${_money(report.totals.remaining)}',
                  style:const TextStyle(fontWeight:FontWeight.bold))),
                if(_authorized(export:true))...[
                  IconButton(onPressed:_exporting?null:()=>_export(report,pdf:true),icon:const Icon(Icons.picture_as_pdf_outlined),tooltip:'تصدير PDF مجمّع'),
                  IconButton(onPressed:_exporting?null:()=>_export(report,pdf:false),icon:const Icon(Icons.table_chart_outlined),tooltip:'تصدير CSV مرتب'),
                ],
              ])),
            Expanded(child:ListView(children:[
              for(final district in report.districts)...[
                Padding(padding:const EdgeInsets.fromLTRB(12,10,12,4),child:Text(district.name,style:Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight:FontWeight.bold))),
                Padding(padding:const EdgeInsets.symmetric(horizontal:12),child:Text('${district.institutions.length} مؤسسة · ${district.totals.count} منتسبًا · إجمالي المقاطعة ${_money(district.totals.remaining)}')),
                for(final school in district.institutions)_school(school),
              ],
            ])),
          ]);
        },
      )),
    ]),
  );
}
