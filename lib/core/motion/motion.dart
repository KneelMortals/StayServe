import 'package:material_ui/material_ui.dart';

/// Whether the interface may **move**.
///
/// Two settings of the system ask for less movement: the "Remove animations"
/// of Android (which Flutter reports as [MediaQueryData.disableAnimations])
/// and the "Reduce Motion" of iOS (which Flutter reports as
/// [MediaQueryData.reduceMotion]). Both are honoured here: a widget which
/// would move shows its end state instead.
bool motionAllowed(BuildContext context) {
  final data = MediaQuery.maybeOf(context);
  if (data == null) return true;
  return !data.disableAnimations && !data.reduceMotion;
}

/// The curve of a soft, quick movement.
///
/// The movement starts fast and settles slowly — the way a sheet of iOS
/// moves when it opens.
const Curve softEase = Curves.easeOutCubic;

/// The curve of a movement which overshoots a little and comes back.
///
/// It is used for the parts which are pressed: a button which is squashed
/// springs back a little further than it was.
const Curve springEase = Curves.easeOutBack;

/// The duration of a movement which reacts to a finger.
const Duration quickMotion = Duration(milliseconds: 180);

/// The duration of a movement between two states of the interface.
const Duration calmMotion = Duration(milliseconds: 280);
