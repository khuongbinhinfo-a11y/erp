import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'erp_navigation_ui.dart';

/// Every callback is the same guarded action used by the touch controls.
/// No Enter mapping: scanner submission must never confirm a payment.
class PosKeyboardActions extends StatelessWidget {
  final VoidCallback? onSearch, onNewBasket, onRefresh, onCheckout;
  final Widget child;
  const PosKeyboardActions({super.key, this.onSearch, this.onNewBasket,
    this.onRefresh, this.onCheckout, required this.child});

  void _invoke(BuildContext context, VoidCallback? action) {
    if (ModalRoute.of(context)?.isCurrent != true ||
        !ErpWorkspaceActivity.isActive(context)) return;
    action?.call();
  }
  @override Widget build(BuildContext context) => CallbackShortcuts(
    bindings: <ShortcutActivator, VoidCallback>{
      if (onSearch != null)
        const SingleActivator(LogicalKeyboardKey.f2, includeRepeats: false): () => _invoke(context, onSearch),
      if (onNewBasket != null)
        const SingleActivator(LogicalKeyboardKey.f4, includeRepeats: false): () => _invoke(context, onNewBasket),
      if (onRefresh != null)
        const SingleActivator(LogicalKeyboardKey.f6, includeRepeats: false): () => _invoke(context, onRefresh),
      if (onCheckout != null)
        const SingleActivator(LogicalKeyboardKey.f8, includeRepeats: false): () => _invoke(context, onCheckout),
    }, child: Focus(autofocus: true, child: child));
}
