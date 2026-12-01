// Focus layers over the page: dialogs, and the base that panels and menus
// share. Each takes a focus scope of its own while it's open, and Back
// closes it.

import 'dart:async';

import '../ui.dart';

/// Runs [onBack] for Back and holds focus in a scope of its own while
/// mounted, returning it to the scope that was active before. With [portal]
/// the layer draws over the whole app wherever it's opened from.
class FocusLayer extends StatefulWidget {
  const FocusLayer({super.key, required this.prefix, required this.onBack, required this.builder, this.portal = true});
  final String prefix;
  final void Function() onBack;
  final Widget Function(BuildContext context, String scope) builder;
  final bool portal;

  @override
  State<FocusLayer> createState() => _FocusLayerState();
}

class _FocusLayerState extends State<FocusLayer> {
  static int _layers = 0;
  static final _open = <String, _FocusLayerState>{};
  late final String scope = '${widget.prefix}-${_layers++}';
  late String previous;
  late final void Function() _removeBack;
  final _portal = OverlayPortalController();

  @override
  void initState() {
    super.initState();
    _removeBack = nav.onBack(scope, () => widget.onBack());
    _portal.show();
    afterFrame(() {
      if (!mounted) return;
      previous = nav.activeScope.value;
      _open[scope] = this;
      nav.setScope(scope, fresh: true);
    });
  }

  // The focus goes back where it was when this layer opened, unless
  // something else, such as a screen opened from the layer, has taken it.
  @override
  void dispose() {
    _removeBack();
    scheduleMicrotask(() {
      if (_open.remove(scope) == null) return;
      // A child can outlive the panel that opened it.
      for (final layer in _open.values) {
        if (layer.previous == scope) layer.previous = previous;
      }
      if (nav.activeScope.value != scope) return;
      var back = previous;
      while (_open[back]?.mounted == false) {
        back = _open[back]!.previous;
      }
      nav.setScope(back);
    });
    super.dispose();
  }

  Widget _layer(BuildContext context) => Scope(name: scope, child: widget.builder(context, scope));

  @override
  Widget build(BuildContext context) => widget.portal ? OverlayPortal(controller: _portal, overlayChildBuilder: _layer) : _layer(context);
}

class DialogChoice {
  const DialogChoice(this.label, this.onSelect);
  final String label;
  final void Function() onSelect;
}

/// Centred question with its choices in a row. The first choice has focus
/// and should be the safe one; Back calls [onCancel].
class Dialog extends StatelessWidget {
  const Dialog({super.key, required this.title, this.body, required this.choices, required this.onCancel, this.wide = false});
  final String title;
  final String? body;
  final List<DialogChoice> choices;
  final void Function() onCancel;

  /// Wider panel for reading, e.g. a full description.
  final bool wide;

  @override
  Widget build(BuildContext context) => FocusLayer(
        prefix: 'dialog',
        onBack: onCancel,
        builder: (context, scope) => Stack(children: [
          const Positioned.fill(child: ColoredBox(color: Color(0xb30b0d12))),
          Positioned(
            left: wide ? 360 : 600,
            top: 0,
            bottom: 0,
            width: wide ? 1200 : 720,
            child: Center(
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.all(44),
                decoration: BoxDecoration(color: C.surface, borderRadius: BorderRadius.circular(D.rPanel)),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                  Text(title, style: inter(34, weight: FontWeight.w700, height: 1.15)),
                  if (body != null && body!.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: ConstrainedBox(
                        constraints: BoxConstraints(maxHeight: wide ? 600 : double.infinity),
                        child: Text(body!, overflow: TextOverflow.fade, style: inter(T.meta, height: 1.5, color: C.ink2)),
                      ),
                    ),
                  const SizedBox(height: 36),
                  Row(children: [
                    for (final (i, c) in choices.indexed)
                      Padding(
                        padding: EdgeInsets.only(left: i > 0 ? 18 : 0),
                        child: Button(label: c.label, autofocus: i == 0, minWidth: 180, onSelect: c.onSelect),
                      ),
                  ]),
                ]),
              ),
            ),
          ),
        ]),
      );
}

/// Long text such as a full description, with Close focused.
class Reader extends StatelessWidget {
  const Reader({super.key, required this.title, required this.text, required this.onClose});
  final String title, text;
  final void Function() onClose;

  @override
  Widget build(BuildContext context) => Dialog(title: title, body: text, choices: [DialogChoice(t('action.close'), onClose)], onCancel: onClose, wide: true);
}
