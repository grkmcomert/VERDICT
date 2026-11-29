/// A successful purchase can unlock the analysis that prompted it.
Future<bool> allowAnalysis({
  required bool premium,
  required bool freeAnalysisUsed,
  required Future<bool> Function() requestPremium,
}) async {
  if (premium || !freeAnalysisUsed) return true;
  return requestPremium();
}
