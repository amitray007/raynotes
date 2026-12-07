import 'package:flutter_test/flutter_test.dart';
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

  test('one slow burst does not move the median', () {
    final frames = [..._frames(100, 6), ..._frames(20, 90)];
    expect(glassTooSlow(frames), isFalse);
  });
}
