import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:raynotes/ui/glass_gate.dart';

List<Duration> _frames(int count, int ms) => List.filled(count, Duration(milliseconds: ms));

void main() {
  test('six consecutive severe raster stalls trigger an early fallback', () {
    expect(glassStalled(_frames(5, 81)), isFalse);
    expect(glassStalled([..._frames(5, 81), ..._frames(1, 20)]), isFalse);
    expect(glassStalled(_frames(6, 81)), isTrue);
  });

  test('keeps glass on until enough frames were seen', () {
    expect(glassTooSlow(_frames(glassGateFrames - 1, 40)), isFalse);
  });

  test('keeps glass on when the median raster time is within the limit', () {
    expect(glassTooSlow(_frames(glassGateFrames, 8)), isFalse);
    expect(glassTooSlow(_frames(glassGateFrames, 20)), isFalse);
  });

  test('turns glass off when the median raster time is over the limit', () {
    expect(glassTooSlow(_frames(glassGateFrames, 21)), isTrue);
  });

  test('a faster screen lowers the limit to its frame budget', () {
    expect(glassGateLimitFor(60), const Duration(milliseconds: 20));
    expect(glassGateLimitFor(120), const Duration(milliseconds: 10));
    final frames = _frames(glassGateFrames, 14);
    expect(glassTooSlow(frames, limit: glassGateLimitFor(60)), isFalse);
    expect(glassTooSlow(frames, limit: glassGateLimitFor(120)), isTrue);
  });

  test('one slow burst does not move the median', () {
    final frames = [..._frames(100, 6), ..._frames(20, 90)];
    expect(glassTooSlow(frames), isFalse);
  });

  testWidgets('web uses frosted glass and native retries live glass each launch', (tester) async {
    Future<GlassFrostedScope?> scope({required bool adaptive, bool? frosted}) async {
      GlassFrostedScope? found;
      await tester.pumpWidget(
        GlassGate(
          adaptive: adaptive,
          frosted: frosted,
          onDecision: (_) async {},
          child: Builder(
            builder: (context) {
              found = GlassFrostedScope.maybeOf(context);
              return const SizedBox.shrink();
            },
          ),
        ),
      );
      return found;
    }

    final glass = await scope(adaptive: true, frosted: true);
    expect(glass?.chrome, kIsWeb);
    expect(glass?.overlays, kIsWeb);
    // Classic draws solid platters.
    final classic = await scope(adaptive: false);
    expect(classic?.overlays, isTrue);
  });
}
