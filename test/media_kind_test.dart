import 'package:e_screen_recorder/features/library/media_tile.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('the library tells recordings from edits and joins', () {
    expect(mediaKindOf('ESR_20261223_085607.mp4'), MediaKind.recording);
    expect(mediaKindOf('ESR_edit_20261223_090000.mp4'), MediaKind.edited);
    expect(mediaKindOf('ESR_edit_20261223_090000.gif'), MediaKind.edited);
    expect(mediaKindOf('ESR_join_20261223_090000.mp4'), MediaKind.joined);
    expect(mediaKindOf('Hướng dẫn máy tính.mp4'), MediaKind.other);
  });
}
