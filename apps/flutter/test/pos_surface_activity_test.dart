import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:erp_distribution/ui/erp_navigation_ui.dart';
import 'package:erp_distribution/ui/pos_keyboard_actions.dart';

class _Probe extends StatefulWidget {
  final FocusNode focus;
  final VoidCallback onCreate, onInit;
  const _Probe({super.key,required this.focus,required this.onCreate,required this.onInit});
  @override State<_Probe> createState()=>_ProbeState();
}
class _ProbeState extends State<_Probe> {
  @override void initState(){super.initState();widget.onInit();}
  @override Widget build(BuildContext context)=>PosKeyboardActions(
    onNewBasket:widget.onCreate,
    onCheckout:widget.onCreate,
    onRefresh:widget.onCreate,
    child:Focus(focusNode:widget.focus,child:const SizedBox.expand()));
}

void main(){
  testWidgets('outgoing POS retains state but loses shortcuts before fade completes',(tester)async{
    var selected=0,created=0,initialized=0;
    late StateSetter change;
    final focus=FocusNode();
    addTearDown(focus.dispose);
    await tester.pumpWidget(MaterialApp(home:Scaffold(body:StatefulBuilder(
      builder:(context,setState){
        change=setState;
        return AnimatedSwitcher(duration:const Duration(milliseconds:300),
          reverseDuration:const Duration(milliseconds:200),
          layoutBuilder:erpStableSwitcherLayout,transitionBuilder:erpFadeSwitcher,
          child:selected==0?_Probe(key:const ValueKey('pos'),focus:focus,
            onCreate:()=>created++,onInit:()=>initialized++):
            const SizedBox.expand(key:ValueKey('other-module')));
      }))));
    await tester.pumpAndSettle();focus.requestFocus();await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.f4);
    expect(created,1);expect(initialized,1);
    final original=tester.state(find.byType(_Probe));
    change(()=>selected=1);
    await tester.pump();
    expect(find.byType(_Probe),findsOneWidget,reason:'Outgoing POS still mounted');
    expect(identical(tester.state(find.byType(_Probe)),original),isTrue,
      reason:'Input fencing must not remount pending workflow state');
    final oldContext=tester.element(find.byType(PosKeyboardActions));
    expect(ModalRoute.of(oldContext)!.isCurrent,isTrue);
    expect(ErpWorkspaceActivity.isActive(oldContext),isFalse);
    // Even a saved shortcut callback must consult the live activity scope.
    final shortcuts=tester.widget<CallbackShortcuts>(find.descendant(
      of:find.byType(_Probe),matching:find.byType(CallbackShortcuts)));
    for(final callback in shortcuts.bindings.values){callback();}
    focus.requestFocus();await tester.pump(const Duration(milliseconds:20));
    await tester.sendKeyEvent(LogicalKeyboardKey.f4);
    await tester.sendKeyEvent(LogicalKeyboardKey.f6);
    await tester.sendKeyEvent(LogicalKeyboardKey.f8);
    expect(created,1);
    expect(initialized,1);
    await tester.pumpAndSettle();expect(find.byType(_Probe),findsNothing);
    change(()=>selected=0);await tester.pumpAndSettle();
    focus.requestFocus();await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.f4);
    expect(created,2);expect(initialized,2);
    expect(tester.takeException(),isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
  testWidgets('inactive outer module wins over active nested section',(tester)async{
    var created=0;
    await tester.pumpWidget(MaterialApp(home:Scaffold(body:ErpWorkspaceActivity(
      active:false,child:ErpWorkspaceActivity(active:true,child:PosKeyboardActions(
        onNewBasket:()=>created++,child:const SizedBox.expand()))))));
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.f4);
    final shortcuts=tester.widget<CallbackShortcuts>(find.byType(CallbackShortcuts));
    for(final callback in shortcuts.bindings.values){callback();}
    expect(created,0);
  });
}
