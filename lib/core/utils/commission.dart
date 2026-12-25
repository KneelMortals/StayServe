/// Rounds a platform-fee amount the same way the Cloud Functions do.
///
/// The server computes the commission with `Math.round(rent * pct / 100)`.
/// The app displays the fee before the server answers (booking dialog,
/// commission examples, request cards), so it has to round to the nearest
/// rupee too instead of truncating the decimals.
double roundedCommissionAmount(double rent, double percentage) {
  final raw = rent * percentage / 100;
  if (!raw.isFinite) return 0;
  return raw.roundToDouble();
}
