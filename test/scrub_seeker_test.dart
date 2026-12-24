import 'package:e_screen_recorder/features/editor/scrub_seeker.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('a drag asks for a few frames, not one per touch, and ends on the last', (tester) async {
    final asked = <int>[];
    final s = ScrubSeeker((ms) async => asked.add(ms));
    // one second of dragging at 60 touches a second
    for (var i = 1; i <= 60; i++) {
      s.to(i * 100);
      await tester.pump(const Duration(milliseconds: 16));
    }
    await tester.pump(const Duration(milliseconds: 400));
    expect(asked.first, 100);
    expect(asked.last, 6000);
    expect(asked.length, inInclusiveRange(5, 9));
    s.dispose();
  });

  testWidgets('a lone step is shown at once; the same place is not asked twice', (tester) async {
    final asked = <int>[];
    final s = ScrubSeeker((ms) async => asked.add(ms));
    s.to(1000);
    expect(asked, [1000]);
    s.to(1010);
    await tester.pump(const Duration(milliseconds: 400));
    expect(asked, [1000]);
    s.reset();
    s.to(1000);
    expect(asked, [1000, 1000]);
    await tester.pump(const Duration(milliseconds: 400));
    s.dispose();
  });
}
