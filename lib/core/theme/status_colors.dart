import 'package:material_ui/material_ui.dart';

import '../constants/enums.dart';

/// The meaning of a colour in the interface.
///
/// The status of a request, a booking or an invoice is always one of these
/// tones. The tones are named after what they **mean**, not after a colour,
/// so that the palette can change without touching the screens.
enum StatusTone {
  /// Nothing to act on — cancelled, inactive, neutral.
  neutral,

  /// Something is waiting — pending, under review.
  warning,

  /// Something is fine — paid, available, confirmed.
  success,

  /// Something needs attention — overdue, failed.
  danger,

  /// A neutral piece of information — a new message, a request.
  info,

  /// A decision of the platform — an admin review, an invoice.
  accent,

  /// A secondary accent — a review, a star.
  highlight,
}

/// The three colours of a status badge.
///
/// A badge is a soft tinted container with a stronger colour in the middle
/// and a readable text on the tint. The three colours are kept together so
/// that a screen cannot mix a light container with a dark foreground.
@immutable
class StatusColors {
  /// The colour of the icon and of the dot.
  final Color accent;

  /// The colour of the text on the [container].
  final Color onAccent;

  /// The soft tinted background of the badge.
  final Color container;

  const StatusColors({
    required this.accent,
    required this.onAccent,
    required this.container,
  });
}

/// The system colours of Apple — the same palette in light and in dark.
///
/// iOS uses one hue per meaning and changes the **brightness** of it for the
/// dark mode; the hue itself stays the same. That is what makes the two modes
/// feel like the same product instead of two different ones.
///
/// The light values are the colours of the light appearance of iOS, the dark
/// values the colours of the dark appearance.
const Map<StatusTone, Color> _lightHues = {
  StatusTone.neutral: Color(0xFF8E8E93),
  StatusTone.warning: Color(0xFFB25000),
  StatusTone.success: Color(0xFF1B7F3B),
  StatusTone.danger: Color(0xFFC9342B),
  StatusTone.info: Color(0xFF0066CC),
  StatusTone.accent: Color(0xFF8A43B8),
  StatusTone.highlight: Color(0xFF0E7C86),
};

const Map<StatusTone, Color> _darkHues = {
  StatusTone.neutral: Color(0xFF98989D),
  StatusTone.warning: Color(0xFFFF9F0A),
  StatusTone.success: Color(0xFF30D158),
  StatusTone.danger: Color(0xFFFF453A),
  StatusTone.info: Color(0xFF0A84FF),
  StatusTone.accent: Color(0xFFBF5AF2),
  StatusTone.highlight: Color(0xFF40C8E0),
};

/// Mixes a colour towards white.
Color _tint(Color color, double amount) =>
    Color.lerp(color, Colors.white, amount)!;

/// Mixes a colour towards black.
Color _shade(Color color, double amount) =>
    Color.lerp(color, Colors.black, amount)!;

/// The colours of a status badge for the current brightness.
///
/// In the **light** mode the badge is a pale tint of the hue with a darker
/// shade of the same hue as the text — the text keeps its contrast on the
/// tint. In the **dark** mode the tint is stronger, the icon is brighter and
/// the text is the bright hue, because a dark shade of a hue would disappear
/// on a dark surface.
StatusColors statusColors(BuildContext context, StatusTone tone) {
  final isDark = Theme.of(context).brightness == Brightness.dark;
  final hue = (isDark ? _darkHues : _lightHues)[tone]!;

  if (isDark) {
    return StatusColors(
      accent: _tint(hue, 0.12),
      onAccent: _tint(hue, 0.06),
      container: hue.withValues(alpha: 0.22),
    );
  }

  return StatusColors(
    accent: _shade(hue, 0.08),
    onAccent: _shade(hue, 0.22),
    container: hue.withValues(alpha: 0.13),
  );
}

/// The tone of a join request.
///
/// The mapping is the same in the list of the student, in the list of the
/// owner and in the list of the admin — the three screens used three
/// different mappings before, so the same status had three different colours
/// depending on where it was shown.
StatusTone joinRequestTone(JoinRequestStatus status) {
  switch (status) {
    case JoinRequestStatus.pending:
      return StatusTone.warning;
    case JoinRequestStatus.studentConfirmed:
      return StatusTone.info;
    case JoinRequestStatus.ownerConfirmed:
      return StatusTone.success;
    case JoinRequestStatus.adminReviewed:
      return StatusTone.highlight;
    case JoinRequestStatus.rejected:
      return StatusTone.danger;
    case JoinRequestStatus.cancelled:
    case JoinRequestStatus.autoClosed:
      return StatusTone.neutral;
  }
}

/// The tone of an invoice.
StatusTone invoiceTone(InvoiceStatus status) {
  switch (status) {
    case InvoiceStatus.pending:
      return StatusTone.warning;
    case InvoiceStatus.paid:
      return StatusTone.success;
    case InvoiceStatus.overdue:
      return StatusTone.danger;
    case InvoiceStatus.cancelled:
      return StatusTone.neutral;
  }
}

/// The tone of a room.
StatusTone roomTone(RoomStatus status) {
  switch (status) {
    case RoomStatus.available:
      return StatusTone.success;
    case RoomStatus.occupied:
      return StatusTone.warning;
    case RoomStatus.inactive:
    case RoomStatus.draft:
      return StatusTone.neutral;
  }
}
