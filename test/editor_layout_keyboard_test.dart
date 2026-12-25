import 'package:e_screen_recorder/features/editor/editor_screen.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('opening the keyboard does not switch the editor layout', () {
    // Oppo CPH2237 portrait body ~411x800; the keyboard takes ~300 of it.
    expect(editorLayoutFor(const Size(411, 800), 0), EditorLayout.column);
    expect(editorLayoutFor(const Size(411, 500), 300), EditorLayout.column);
    // Landscape body with the keyboard up stays side by side.
    expect(editorLayoutFor(const Size(860, 360), 0), EditorLayout.side);
    expect(editorLayoutFor(const Size(860, 150), 210), EditorLayout.side);
  });

  test('a short screen and a phone on its side still get their layouts', () {
    expect(editorLayoutFor(const Size(360, 480), 0), EditorLayout.short);
    expect(editorLayoutFor(const Size(800, 380), 0), EditorLayout.side);
  });

  test('a tablet or an unfolded foldable gets the large layout, typing or not', () {
    expect(editorLayoutFor(const Size(1000, 700), 0), EditorLayout.large);
    // Galaxy Z Fold, inner screen, then with its keyboard up.
    expect(editorLayoutFor(const Size(752, 720), 0), EditorLayout.large);
    expect(editorLayoutFor(const Size(752, 400), 320), EditorLayout.large);
    // Half of a split screen is a phone again.
    expect(editorLayoutFor(const Size(400, 720), 0), EditorLayout.column);
  });
}
