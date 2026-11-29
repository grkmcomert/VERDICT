import 'package:flutter_test/flutter_test.dart';
import 'package:unfollowerscurrent/analysis_access.dart';

void main() {
  test('Premium can repeat analyses after the free allowance is used',
      () async {
    for (var attempt = 0; attempt < 3; attempt++) {
      expect(
          await allowAnalysis(
              premium: true,
              freeAnalysisUsed: true,
              requestPremium: () async => fail('Unexpected paywall')),
          isTrue);
    }
  });

  test('the first free analysis runs without an upgrade prompt', () async {
    expect(
        await allowAnalysis(
            premium: false,
            freeAnalysisUsed: false,
            requestPremium: () async => fail('Unexpected paywall')),
        isTrue);
  });

  test('a repeat free analysis requires a successful upgrade', () async {
    for (final purchased in [false, true]) {
      var prompts = 0;
      final allowed = await allowAnalysis(
          premium: false,
          freeAnalysisUsed: true,
          requestPremium: () async {
            prompts++;
            return purchased;
          });
      expect(prompts, 1);
      expect(allowed, purchased);
    }
  });
}
