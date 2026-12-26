import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show Offset, Rect, Size;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart' show Color;
import 'package:flutter/services.dart' show PlatformException;

import '../../core/diag.dart';
import '../../core/native_recorder.dart';
import '../../core/screen_awake.dart';
import '../marker/marker_spec.dart';
import '../marker/marker_timing.dart';
import 'auto_director.dart';
import 'caption_models.dart';
import 'edit_project.dart';
import 'touch_log.dart';
import 'captions_from_speech.dart';
import 'srt.dart';
import 'export_presets.dart';
import 'project_template.dart';
import 'project_store.dart';

export 'export_presets.dart' show ExportQuality;

enum ExportPhase { idle, running, done, error }

class ExportState {
  const ExportState({
    this.phase = ExportPhase.idle,
    this.progress = 0,
    this.result,
    this.errorCode,
    this.errorMessage,
  });
  final ExportPhase phase;
  final double progress;
  final ExportDoneEvent? result;
  final String? errorCode;

  /// What the exporter said went wrong (shown small under the error, for support).
  final String? errorMessage;
}

/// What one undo step did, so the history list can say it in words. The controller stores only the
/// kind (no translated text), keeping the model free of UI language.
enum EditAction {
  edit,
  autoDirect,
  findTouches,
  silenceCut,
  markers,
  captions,
  clip,
  text,
  look,
  audio,
  template,
}

class RenderedImage {
  const RenderedImage(this.png, this.w, this.h);
  final Uint8List png;

  /// Size in frame pixels. For markers (square, anchor in the centre) w == h == 2 * half.
  final double w;
  final double h;
}

/// Editing state for one video: the project, selection, playhead, undo/redo, autosave, export.
/// Platform calls go through [NativeRecorder] so the whole thing is testable with a fake.
class EditorController extends ChangeNotifier {
  EditorController({
    required EditProject project,
    required this.native,
    required this.store,
    this.autosaveDelay = const Duration(milliseconds: 500),
  }) {
    _project = project;
    // An event that cannot be read is logged; it must not go unhandled (audit 22/12 Flutter).
    _sub = native.events.listen(
      _onEvent,
      onError: (Object e) => diag('editor event error: $e'),
    );
  }

  final NativeRecorder native;
  final ProjectStore store;
  final Duration autosaveDelay;
  late final StreamSubscription<RecEvent> _sub;

  late EditProject _project;
  EditProject get project => _project;

  /// Playhead on the OUTPUT timeline (the edited video), in ms.
  int _outMs = 0;
  int get outMs => _outMs;

  /// Ticks with the playhead while playing. Playback moves the playhead ~25 times a second; telling
  /// every listener of the controller each time rebuilt the whole editor, so only the widgets that show
  /// the playhead (stage, timeline, clock, extra players) listen to this as well, via [withPlayhead].
  final ValueNotifier<int> playhead = ValueNotifier<int>(0);

  /// The controller and the playhead together.
  late final Listenable withPlayhead = Listenable.merge([this, playhead]);
  int get sourceMs => _project.outToSource(_outMs);

  bool playing = false;
  String? selectedId;
  int selectedSegment = 0;

  final List<EditProject> _undo = [];
  final List<EditProject> _redo = [];

  /// Kind of each step, parallel to [_undo] / [_redo].
  final List<EditAction> _undoActions = [];
  final List<EditAction> _redoActions = [];
  bool get canUndo => _undo.isNotEmpty;
  bool get canRedo => _redo.isNotEmpty;

  /// Steps that can be undone, newest first, for the history sheet.
  List<EditAction> get undoHistory => _undoActions.reversed.toList();

  /// Steps already undone, newest first (what [redo] would bring back).
  List<EditAction> get redoHistory => _redoActions.reversed.toList();

  /// Goes back [steps] undo steps at once (the history sheet's "jump to here").
  void jumpBack(int steps) {
    for (var i = 0; i < steps && canUndo; i++) {
      undo();
    }
  }

  ExportState exportState = const ExportState();

  // ---- waveform -------------------------------------------------------------------------------

  /// Slice length of [waveform].
  static const waveBucketMs = 50;

  /// Peak level (0..1) of the source sound per [waveBucketMs], for the timeline. Null until it has
  /// been read, and for a recording without sound.
  List<double>? waveform;

  /// Reads the waveform in the background; the timeline redraws when it arrives.
  Future<void> loadWaveform() async {
    try {
      final w = await native.waveform(
        _project.sourceUri,
        _project.durationMs,
        waveBucketMs,
      );
      if (_disposed) return;
      waveform = w;
      notifyListeners();
    } catch (_) {
      // No waveform is not an error: the timeline just stays plain.
    }
  }

  // ---- auto direct ----------------------------------------------------------------------------

  DirectorOptions directorOptions = const DirectorOptions();
  bool directing = false;

  /// What the project holds after the last auto-direct pass (zooms, numbered steps, sped-up stretches).
  ({int zooms, int steps, int idle})? lastDirect;

  void setDirectorOptions(DirectorOptions o) {
    directorOptions = o;
    notifyListeners();
  }

  /// Zoom into markers, renumber steps and speed up still stretches, as one undoable step.
  Future<void> directAuto() async {
    if (directing) return;
    directing = true;
    notifyListeners();
    try {
      final before = _project;
      var ranges = <TimeRange>[];
      if (directorOptions.idle) {
        ranges = await native.analyzeIdle(before.sourceUri, before.durationMs);
      }
      if (_disposed) return;
      final next = AutoDirector.direct(
        _project,
        directorOptions,
        idleRanges: ranges,
      );
      // Totals in the project, not just what this pass added: the recording may already carry zooms.
      lastDirect = (
        zooms: next.zooms.length,
        steps: next.markers
            .where((m) => m.spec.type == MarkerType.number)
            .length,
        idle: next.segments.where((s) => s.speed > 1).length,
      );
      _apply(next, action: EditAction.autoDirect);
    } finally {
      directing = false;
      if (!_disposed) notifyListeners();
    }
  }

  /// What the last "build from touches" found: touches, typing steps, and whether their places were known.
  ({int taps, int typing, bool placed})? lastTouches;

  /// An older project only knows how many touches were heard. Far fewer dots than that: the recording has none
  /// (it happens with "show taps" on), and what was found only looks like one.
  static bool _dotsMissing(EditProject p, List<TouchEvent> events) {
    final heard = p.autoHeard ?? 0;
    return p.heardMs.isEmpty &&
        heard >= 5 &&
        events.where((e) => e.hasPosition).length < heard * 0.4;
  }

  /// Looks for the places of the touches again and draws marks, captions and freezes from them, as one
  /// undoable step, in place of the automatic marks that are there. Only a place that was SEEN (the spot of
  /// "show taps") gets a mark: this used to put every touch in the middle of the picture, on top of the right
  /// marks. When no place is seen nothing changes, and [lastTouches] says so.
  Future<void> directFromTouches({
    required DirectorOptions options,
    required String stepPrefix,
  }) async {
    if (directing) return;
    directing = true;
    notifyListeners();
    try {
      final src = _project;
      final times = src.heardMs.isNotEmpty
          ? src.heardMs
          : [
              for (final t in await native.scanTouches(
                src.sourceUri,
                src.durationMs,
                mode: 'dots',
              ))
                t.tMs,
            ];
      if (_disposed) return;
      final found = times.isEmpty
          ? const <RawTouch>[]
          : await native.locateTouches(
              src.sourceUri,
              times,
              // A scan for dots looked at the navigation bar too; no need to go through the video again.
              missed: src.heardMs.isNotEmpty,
              // Times that came from the dots themselves: the dots are there, whatever the switch says now.
              showTaps: src.heardMs.isEmpty ? true : src.tapsShown,
            );
      if (_disposed) return;
      final events = TouchClassifier.classify([
        for (final p in found) p.exact ? p : p.withoutPlace(),
      ]);
      lastTouches = (
        taps: events.where((e) => e.kind == TouchKind.tap).length,
        typing: events
            .where((e) => e.kind == TouchKind.input)
            .map((e) => e.group)
            .toSet()
            .length,
        placed: events.any((e) => e.hasPosition) && !_dotsMissing(src, events),
      );
      if (!lastTouches!.placed) return;
      // The project is taken only after the last wait: an edit made while the still stretches were
      // being found (seconds on a long video) was overwritten (audit 22/12 Flutter #7).
      final idle = options.idle
          ? await native.analyzeIdle(src.sourceUri, src.durationMs)
          : null;
      if (_disposed) return;
      var base = _project;
      if (idle != null) base = AutoDirector.speedUpIdle(base, idle);
      final old = autoMarks;
      final zoomed = base.zooms.length;
      for (final m in old) {
        base = AutoDirector.withoutMark(base, m).$1;
      }
      final rezoom = base.zooms.length < zoomed;
      base = base.copyWith(
        texts: [
          for (final t in base.texts)
            if (!t.id.startsWith('typ_') && !t.id.startsWith('typd_')) t,
        ],
      );
      // The new marks look like the ones they replace.
      final like = old.firstOrNull;
      final o = options.copyWith(
        guessUnknown: false,
        markerType: like?.spec.type,
        markerColor: like?.spec.color,
        markerThickness: like?.spec.thickness,
        markerScale: like?.spec.scale,
      );
      var next = AutoDirector.fromTouches(
        base,
        events,
        o,
        stepPrefix: stepPrefix,
      );
      if (rezoom) next = AutoDirector.autoZoom(next, o);
      // A new pass replaces the old marks, so marks parked by the review panel are obsolete.
      _turnedOff.clear();
      _apply(next, action: EditAction.findTouches);
    } finally {
      directing = false;
      if (!_disposed) notifyListeners();
    }
  }

  /// Puts the playhead a moment before the first freeze made by the director, so playing shows it.
  void seekToFirstFreeze() {
    final starts = _project.segmentOutStarts;
    for (var i = 0; i < _project.segments.length; i++) {
      if (_project.segments[i].isStill) {
        seekOut((starts[i] - 1200).clamp(0, _project.outDurationMs));
        return;
      }
    }
  }

  // ---- reviewing the automatic marks ----------------------------------------------------------

  /// Marks made by a find-touches pass, in timeline order, for the review panel.
  List<MarkerItem> get autoMarks =>
      [
        for (final m in _project.markers)
          if (m.isAuto) m,
      ]..sort((a, b) => a.cueStartMs.compareTo(b.cueStartMs));

  /// Puts the playhead on a mark and picks it, for the review panel's rows.
  void focusMark(String id) {
    final m = _project.markers.where((e) => e.id == id).firstOrNull;
    if (m == null) return;
    selectedId = id;
    multiMarkerIds.remove(id);
    seekOut(_project.sourceToOut(m.takeMs));
  }

  /// Moves a mark so that its press is at source time [takeMs], and the playhead with it. One undo step.
  void moveMarkTo(String id, int takeMs) {
    final m = _project.markers.where((e) => e.id == id).firstOrNull;
    if (m == null) return;
    final cue = (takeMs - MarkerTiming.cueMs).clamp(
      0,
      math.max(0, _project.durationMs - 300),
    ).toInt();
    if (cue != m.cueStartMs) {
      _apply(
        AutoDirector.moveMarkParts(
          _project,
          id,
          m.takeMs,
          cue + MarkerTiming.cueMs,
        ).upsertMarker(m.copyWith(cueStartMs: cue)),
        action: EditAction.markers,
      );
    }
    seekOut(_project.sourceToOut(cue + MarkerTiming.cueMs));
  }

  /// After mark [id] was dragged away from source time [from]: what was made for it goes with it (same undo step).
  void endMarkDrag(String id, int from) {
    final m = _project.markers.where((e) => e.id == id).firstOrNull;
    if (m == null) return;
    final next = AutoDirector.moveMarkParts(_project, id, from, m.takeMs);
    if (!identical(next, _project)) _apply(next, record: false);
  }

  /// The mark's press goes where the playhead is.
  void moveMarkToPlayhead(String id) => moveMarkTo(id, _newSpan(0).start);

  /// The mark before (-1) or after (1) [id] in time, or null at the end of the row.
  MarkerItem? markBeside(String id, int step) {
    final all = [..._project.markers]
      ..sort((a, b) => a.takeMs.compareTo(b.takeMs));
    final i = all.indexWhere((m) => m.id == id) + step;
    return i < 0 || i >= all.length ? null : all[i];
  }

  /// The marks "change all" works on: the ticked ones, or every one.
  Iterable<MarkerItem> get batchMarks => multiMarkerIds.isEmpty
      ? _project.markers
      : _project.markers.where((m) => multiMarkerIds.contains(m.id));

  /// How many marks stand on a guessed place instead of one seen in the video.
  int get estimatedMarkCount =>
      _project.markers.where((m) => m.estimated).length;

  /// Every automatic mark the review panel has turned off at some point, by id. Which of them are off
  /// NOW is read from the project ([_parkedAutoMarks]), so undo and redo cannot leave this list out of
  /// step: it listed a mark twice after undoing a turn-off and lost it after undoing a turn-on (audit
  /// 22/12 Flutter #6).
  final Map<String, MarkExtras> _turnedOff = {};

  /// The marks turned off and still out of the video: the switch can turn them back on.
  List<MarkerItem> get _parkedAutoMarks {
    final inVideo = {for (final m in _project.markers) m.id};
    return [
      for (final e in _turnedOff.values)
        if (!inVideo.contains(e.mark.id)) e.mark,
    ];
  }

  /// Every automatic mark still worth reviewing: the ones in the video, then the ones turned off.
  List<MarkerItem> get reviewMarks =>
      [
        for (final m in _project.markers)
          if (m.isAuto) m,
        ..._parkedAutoMarks,
      ]..sort((a, b) => a.cueStartMs.compareTo(b.cueStartMs));

  int get parkedAutoMarkCount => _parkedAutoMarks.length;

  /// Touches heard while recording when that automatic pass left no mark at all (null otherwise,
  /// also once a "find touches" pass ran here). The editor says so instead of a silent empty draft.
  int? get autoPassWithoutMarks {
    final heard = _project.autoHeard;
    if (heard == null || lastTouches != null) return null;
    return reviewMarks.isEmpty ? heard : null;
  }

  /// Turns one automatic mark off (gone from the video) or back on, as one undoable step.
  void toggleAutoMark(String id) {
    final m = _project.markers.where((e) => e.id == id).firstOrNull;
    if (m != null) {
      final (next, extras) = AutoDirector.withoutMark(_project, m);
      _turnedOff[id] = extras;
      if (selectedId == id) selectedId = null;
      multiMarkerIds.remove(id);
      _apply(next, action: EditAction.markers);
      return;
    }
    final off = _turnedOff[id];
    if (off == null) return;
    _apply(AutoDirector.withMark(_project, off), action: EditAction.markers);
  }

  /// Brings back every mark turned off in the review panel, as one undoable step.
  void restoreParkedMarks() {
    final parked = _parkedAutoMarks;
    if (parked.isEmpty) return;
    var p = _project;
    for (final m in parked) {
      p = AutoDirector.withMark(p, _turnedOff[m.id]!);
    }
    _apply(p, action: EditAction.markers);
  }

  /// Drops the marks whose place was guessed, as one undoable step. Returns how many went.
  int removeEstimatedMarks() {
    final gone = _project.markers.where((m) => m.estimated).toList();
    if (gone.isEmpty) return 0;
    final ids = {for (final m in gone) m.id};
    if (selectedId != null && ids.contains(selectedId)) selectedId = null;
    multiMarkerIds.removeAll(ids);
    _turnedOff.removeWhere((id, _) => ids.contains(id));
    var next = _project;
    for (final m in gone) {
      next = AutoDirector.withoutMark(next, m).$1;
    }
    _apply(next, action: EditAction.markers);
    return gone.length;
  }

  /// Looks for the real place of the guessed marks again. A mark whose place is found stops being
  /// "estimated"; one undoable step. Returns how many places were found.
  Future<int> relocateEstimatedMarks() async {
    final low = _project.markers
        .where((m) => m.estimated && m.touchMs != null)
        .toList();
    if (low.isEmpty) return 0;
    final places = await native.locateTouches(_project.sourceUri, [
      for (final m in low) m.touchMs!,
    ], showTaps: _project.tapsShown);
    if (_disposed) return 0;
    var p = _project;
    var found = 0;
    for (final was in low) {
      // The mark as it is now; one deleted while looking stays deleted (audit 22/12 Flutter #7).
      final m = p.markers.where((e) => e.id == was.id).firstOrNull;
      if (m == null) continue;
      final place = places
          // Guessed again is not found.
          .where((r) => r.tMs == m.touchMs && r.hasPosition && r.exact)
          .firstOrNull;
      if (place == null) continue;
      final spec = AutoDirector.tapSpec(
        m.spec.type,
        place.x!.clamp(0.0, 1.0),
        place.y!.clamp(0.0, 1.0),
        m.spec.number,
        frameW: p.frameW,
        frameH: p.frameH,
        color: m.spec.color,
        thickness: m.spec.thickness,
      ).copyWith(
        scale: m.spec.scale,
        opacity: m.spec.opacity,
        rotation: m.spec.rotation,
      );
      p = p.upsertMarker(m.copyWith(spec: spec, estimated: false));
      found++;
    }
    if (found > 0) _apply(p, action: EditAction.markers);
    return found;
  }

  // ---- cutting silence ------------------------------------------------------------------------

  /// Ranges found by the last "find silence" pass, in source time.
  List<TimeRange>? idleCandidates;

  /// Which of those the person wants cut (indices into [idleCandidates]).
  final Set<int> idlePicked = {};

  /// A silence shorter than this is not offered (it is a breath, not a pause).
  int silenceMinMs = 1500;

  /// Kept at each end of a cut so a word starting at the edge is not clipped; 0 cuts the whole gap.
  int silencePadMs = 200;

  /// Speed of the parts that stay (1 = normal).
  double silenceKeepSpeed = 1;

  bool findingSilence = false;

  /// What the last applied cut did, for the panel's confirmation line.
  ({int ranges, int removedMs, int resultMs})? lastSilenceCut;

  Future<void> findSilence() async {
    if (findingSilence) return;
    findingSilence = true;
    notifyListeners();
    try {
      final raw = await native.analyzeIdle(
        _project.sourceUri,
        _project.durationMs,
      );
      if (_disposed) return;
      idleCandidates = [...raw]..sort((a, b) => a.startMs.compareTo(b.startMs));
      idlePicked
        ..clear()
        ..addAll([
          for (var i = 0; i < idleCandidates!.length; i++)
            if (idleCandidates![i].endMs - idleCandidates![i].startMs >=
                silenceMinMs)
              i,
        ]);
    } finally {
      findingSilence = false;
      if (!_disposed) notifyListeners();
    }
  }

  void setSilenceMin(int ms) {
    silenceMinMs = ms.clamp(500, 3000);
    notifyListeners();
  }

  void setSilencePad(int ms) {
    silencePadMs = ms.clamp(0, 500);
    notifyListeners();
  }

  void setSilenceKeepSpeed(double x) {
    silenceKeepSpeed = x.clamp(1.0, 8.0);
    notifyListeners();
  }

  void toggleSilenceRange(int i) {
    if (!idlePicked.remove(i)) idlePicked.add(i);
    notifyListeners();
  }

  void pickAllSilence() {
    idlePicked
      ..clear()
      ..addAll([
        for (var i = 0; i < (idleCandidates?.length ?? 0); i++)
          if (idleCandidates![i].endMs - idleCandidates![i].startMs >=
              silenceMinMs)
            i,
      ]);
    notifyListeners();
  }

  /// The picked ranges long enough to cut at the current threshold.
  List<TimeRange> get pickedSilence => [
    for (var i = 0; i < (idleCandidates?.length ?? 0); i++)
      if (idlePicked.contains(i) &&
          idleCandidates![i].endMs - idleCandidates![i].startMs >=
              silenceMinMs)
        idleCandidates![i],
  ];

  /// How much the picked ranges would remove, without changing anything. Only the part still in the
  /// edit counts, and a still or blank stretch is never cut.
  ({int ranges, int removedMs, int resultMs}) silencePlan() {
    var removed = 0;
    var n = 0;
    for (final r in pickedSilence) {
      final start = r.startMs + silencePadMs;
      final end = r.endMs - silencePadMs;
      if (end - start < EditProject.minSegmentMs) continue;
      n++;
      for (final s in _project.segments) {
        if (s.isStill || s.blank) continue;
        final a = math.max(start, s.startMs);
        final b = math.min(end, s.endMs);
        if (b > a) removed += ((b - a) / s.speed).round();
      }
    }
    return (
      ranges: n,
      removedMs: removed,
      resultMs: math.max(0, _project.outDurationMs - removed),
    );
  }

  /// Cuts the picked silence in one undoable step; the kept parts can be sped up too. Returns what
  /// was done, or null when nothing could be cut.
  ({int ranges, int removedMs, int resultMs})? applySilenceCut() {
    final plan = silencePlan();
    if (plan.ranges == 0) return null;
    var p = AutoDirector.cutRanges(
      _project,
      pickedSilence,
      padMs: silencePadMs,
    );
    if (silenceKeepSpeed > 1.001) {
      for (var i = 0; i < p.segments.length; i++) {
        final s = p.segments[i];
        // Existing speed work is left alone: this pass only changes normal-speed parts.
        if (s.isStill || s.blank || (s.speed - 1).abs() > 1e-9) continue;
        p = p.setSpeed(i, silenceKeepSpeed);
      }
    }
    idleCandidates = null;
    idlePicked.clear();
    lastSilenceCut = plan;
    _apply(p, action: EditAction.silenceCut);
    return plan;
  }

  Timer? _saveTimer;
  bool _disposed = false;

  // ---- playhead -------------------------------------------------------------------------------

  void seekOut(int ms) {
    _outMs = ms.clamp(0, _project.outDurationMs);
    _syncSegmentSelection();
    notifyListeners();
  }

  /// Called by [PlaybackDriver] with the output time while playing (no re-seek of the player).
  void setOutFromPlayer(int out) {
    _outMs = out.clamp(0, _project.outDurationMs);
    final before = selectedSegment;
    final i = _project.segmentAtOut(_outMs);
    if (i >= 0 && !multiSelect) selectedSegment = i;
    playhead.value = _outMs;
    // Crossing into another clip changes what the tools show: then everyone hears about it.
    if (selectedSegment != before) notifyListeners();
  }

  /// One video frame at 30 fps, for frame-accurate stepping.
  static const frameMs = 33;

  void stepFrame(int frames) => seekOut(_outMs + frames * frameMs);

  void _syncSegmentSelection() {
    final i = _project.segmentAtOut(_outMs);
    if (i >= 0 && !multiSelect) selectedSegment = i;
  }

  // ---- multi-selection of segments ------------------------------------------------------------

  bool multiSelect = false;
  final Set<int> multiSelected = {};

  /// Marks picked while multi-select is on (the batch look change applies to these, or to every mark
  /// when none is picked).
  final Set<String> multiMarkerIds = {};

  void setMultiSelect(bool on) {
    multiSelect = on;
    multiMarkerIds.clear();
    multiSelected
      ..clear()
      ..addAll(on ? {selectedSegment} : const <int>{});
    notifyListeners();
  }

  /// Selected segments in sequence order (just the current one when not in multi-select).
  List<int> get activeSegments {
    if (!multiSelect || multiSelected.isEmpty) return [selectedSegment];
    return multiSelected.toList()..sort();
  }

  /// Selects every clip of the video row (multi-select on).
  void selectAllSegments() {
    multiSelect = true;
    multiMarkerIds.clear();
    multiSelected
      ..clear()
      ..addAll([for (var i = 0; i < _project.segments.length; i++) i]);
    selectedId = null;
    notifyListeners();
  }

  /// Selects clip [i] and every clip after it.
  void selectSegmentsFrom(int i) {
    multiSelect = true;
    multiMarkerIds.clear();
    multiSelected
      ..clear()
      ..addAll([for (var k = i; k < _project.segments.length; k++) k]);
    selectedSegment = i;
    selectedId = null;
    notifyListeners();
  }

  /// Multi-select only keeps the current clip.
  void clearSegmentSelection() {
    multiSelected
      ..clear()
      ..add(selectedSegment);
    notifyListeners();
  }

  void toggleMarker(String id) {
    final cur = selectedId;
    if (cur != null && cur != id && _project.markers.any((m) => m.id == cur)) {
      multiMarkerIds.add(cur);
    }
    selectedId = null;
    if (!multiMarkerIds.remove(id)) multiMarkerIds.add(id);
    notifyListeners();
  }

  void selectAllMarkers() {
    multiSelect = true;
    multiMarkerIds
      ..clear()
      ..addAll(_project.markers.map((m) => m.id));
    selectedId = null;
    notifyListeners();
  }

  void clearMarkerSelection() {
    multiMarkerIds.clear();
    notifyListeners();
  }

  /// One undo step: change kind / colour / thickness of the picked marks (every mark when none picked).
  /// [only] limits it to that one mark, whatever is picked.
  void restyleMarkers({
    MarkerType? type,
    Color? color,
    double? thickness,
    String? only,
  }) {
    final ids = only != null
        ? {only}
        : multiMarkerIds.isEmpty
        ? null
        : Set<String>.of(multiMarkerIds);
    _apply(
      AutoDirector.restyleMarkers(
        _project,
        type: type,
        color: color,
        thickness: thickness,
        ids: ids,
      ),
      action: EditAction.markers,
    );
    notifyListeners();
  }

  void toggleSegment(int i) {
    if (!multiSelect) {
      selectSegment(i);
      return;
    }
    if (!multiSelected.remove(i)) multiSelected.add(i);
    if (multiSelected.isEmpty) multiSelected.add(i);
    selectedSegment = i;
    selectedId = null;
    notifyListeners();
  }

  /// Source time the picture should show instead of the playhead's while an edge is being trimmed (null =
  /// the playhead): cutting without seeing the frame at the cut is guesswork.
  int? peekSourceMs;

  void peek(int? sourceMs) {
    if (peekSourceMs == sourceMs) return;
    peekSourceMs = sourceMs;
    notifyListeners();
  }

  void setPlaying(bool v) {
    if (playing == v) return;
    playing = v;
    ScreenAwake.set(this, v);
    notifyListeners();
  }

  // ---- history --------------------------------------------------------------------------------

  void _apply(
    EditProject next, {
    bool record = true,
    EditAction action = EditAction.edit,
  }) {
    if (identical(next, _project)) return;
    _rangeFrom = null;
    if (record || _gesturePending) {
      _gesturePending = false;
      _undo.add(_project);
      _undoActions.add(action);
      if (_undo.length > 60) {
        _undo.removeAt(0);
        _undoActions.removeAt(0);
      }
      _redo.clear();
      _redoActions.clear();
    }
    _project = next;
    _outMs = _outMs.clamp(0, _project.outDurationMs);
    if (selectedSegment >= _project.segments.length) {
      selectedSegment = _project.segments.length - 1;
    }
    _scheduleSave();
    notifyListeners();
  }

  /// Puts an edit made elsewhere in as one undoable step (tests: a project of an older version).
  @visibleForTesting
  void applyForTest(EditProject next) => _apply(next);

  void undo() {
    if (_undo.isEmpty) return;
    _rangeFrom = null;
    _redo.add(_project);
    _redoActions.add(_undoActions.removeLast());
    _project = _undo.removeLast();
    _outMs = _outMs.clamp(0, _project.outDurationMs);
    selectedSegment = selectedSegment.clamp(0, _project.segments.length - 1);
    if (selectedId != null && !_hasOverlay(selectedId!)) selectedId = null;
    _scheduleSave();
    notifyListeners();
  }

  void redo() {
    if (_redo.isEmpty) return;
    _rangeFrom = null;
    _undo.add(_project);
    _undoActions.add(_redoActions.removeLast());
    _project = _redo.removeLast();
    _outMs = _outMs.clamp(0, _project.outDurationMs);
    selectedSegment = selectedSegment.clamp(0, _project.segments.length - 1);
    _scheduleSave();
    notifyListeners();
  }

  bool _hasOverlay(String id) =>
      _project.markers.any((e) => e.id == id) ||
      _project.texts.any((e) => e.id == id) ||
      _project.covers.any((e) => e.id == id) ||
      _project.zooms.any((e) => e.id == id) ||
      _project.images.any((e) => e.id == id) ||
      _project.shapes.any((e) => e.id == id) ||
      _project.pips.any((e) => e.id == id) ||
      _project.audioTracks.any((e) => e.id == id);

  void _scheduleSave() {
    _saveTimer?.cancel();
    _saveTimer = Timer(autosaveDelay, flush);
  }

  /// Writes the project now (also called when leaving the screen).
  Future<void> flush() async {
    _saveTimer?.cancel();
    try {
      await store.save(_project);
    } catch (e) {
      // Phone storage full, for instance. The edit is still in memory: an export must go on (it waited
      // here forever, "exporting" at 0 %), and the next change tries to save again.
      debugPrint('esr.saveFailed $e');
    }
  }

  // ---- cutting --------------------------------------------------------------------------------

  /// Cuts the segment under the playhead in two (by output time, so a repeated segment is cut
  /// where the playhead really is).
  /// False when nothing was cut (the playhead is on the edge of the clip, or on a still): the panel says so.
  bool split() {
    final next = _project.splitAtOut(_outMs);
    if (identical(next, _project)) return false;
    _apply(next, action: EditAction.clip);
    selectedSegment = _project
        .segmentAtOut(_outMs)
        .clamp(0, _project.segments.length - 1);
    multiSelected.clear();
    notifyListeners();
    return true;
  }

  /// Drops the part of the clip under the playhead that lies before it ([before]) or after it: a cut and
  /// a delete as ONE undo step. The rest of the clip keeps its look at the edge that was not touched (the
  /// change into it, its fades). False when the playhead is on the edge of the clip, or on a still.
  bool trimAtPlayhead({required bool before}) {
    final i = _project.segmentAtOut(_outMs);
    final cut = _project.splitAtOut(_outMs);
    if (i < 0 || identical(cut, _project)) return false;
    final old = _project.segments[i];
    final kept = before
        ? cut.segments[i + 1].copyWith(
            transition: old.transition,
            fadeInMs: old.fadeInMs,
          )
        : cut.segments[i].copyWith(fadeOutMs: old.fadeOutMs);
    final next = cut.copyWith(
      segments: [...cut.segments]..replaceRange(i, i + 2, [kept]),
    );
    multiSelected.clear();
    _apply(next, action: EditAction.clip);
    final start = _project.segmentOutStarts[i];
    selectedSegment = i;
    seekOut(before ? start : start + _project.segments[i].outLengthMs - 1);
    return true;
  }

  /// Ripple delete of the selected segment(s): the rest moves up.
  void deleteSelectedSegment() {
    final idx = activeSegments.toSet();
    _apply(
      idx.length > 1
          ? _project.deleteSegments(idx)
          : _project.deleteSegment(idx.first),
      action: EditAction.clip,
    );
    multiSelected.clear();
    if (multiSelect) multiSelected.add(selectedSegment);
  }

  /// Delete but keep the time: the segment becomes a black gap of the same length.
  void blankSelectedSegment() {
    var next = _project;
    for (final i in activeSegments) {
      next = next.blankSegment(i);
    }
    _apply(next, action: EditAction.clip);
  }

  void duplicateSelectedSegment() {
    final idx = activeSegments;
    var next = _project;
    // Highest index first so earlier indexes stay valid.
    for (final i in idx.reversed) {
      next = next.duplicateSegment(i);
    }
    _apply(next, action: EditAction.clip);
    selectedSegment = idx.last + idx.length;
  }

  /// Inserts a freeze frame of the frame under the playhead after the current segment.
  void freezeAtPlayhead({int ms = 2000}) {
    final i = _project.segmentAtOut(_outMs);
    if (i < 0) return;
    final s = _project.segments[i];
    if (s.isStill) return;
    final t = sourceMs.clamp(0, _project.durationMs - 1);
    final start = _project.segmentOutStarts[i];
    final local = _outMs - start;
    var proj = _project;
    var pos = i + 1;
    if (local < EditProject.minSegmentMs) {
      pos = i; // at the very start: the still goes before the segment
    } else if (s.outLengthMs - local >= EditProject.minSegmentMs) {
      proj = proj.splitAtOut(_outMs); // in the middle: cut there first
    }
    _apply(proj.insertFreezeAt(pos, t, ms: ms), action: EditAction.clip);
    selectedSegment = pos;
  }

  void setFreezeMs(int ms) =>
      _apply(_project.setFreezeMs(selectedSegment, ms), action: EditAction.clip);

  /// Drag-reorder.
  void moveSegmentTo(int from, int to) {
    final next = _project.moveSegmentTo(from, to);
    if (!identical(next, _project)) {
      _apply(next, action: EditAction.clip);
      selectedSegment = to;
      multiSelected.clear();
      if (multiSelect) multiSelected.add(to);
    }
  }

  /// Applies [op] to each selected segment as ONE undo step.
  void _eachActive(
    EditProject Function(EditProject p, int i) op, {
    EditAction action = EditAction.clip,
  }) {
    var next = _project;
    for (final i in activeSegments) {
      next = op(next, i);
    }
    _apply(next, action: action);
  }

  /// Same as [_eachActive] but without an undo step (a slider drag is one step, see [beginGesture]).
  void _eachActiveLive(EditProject Function(EditProject p, int i) op) {
    var next = _project;
    for (final i in activeSegments) {
      next = op(next, i);
    }
    _apply(next, record: false);
  }

  void setSpeedLive(double speed) =>
      _eachActiveLive((p, i) => p.setSpeed(i, speed));

  void setSpeedRampLive(double from, double to) =>
      _eachActiveLive((p, i) => p.setSpeedRamp(i, from, to));

  void setFreezeMsLive(int ms) =>
      _apply(_project.setFreezeMs(selectedSegment, ms), record: false);

  void setTransitionLive(Transition t) =>
      _eachActiveLive((p, i) => p.setTransition(i, t));

  void setSegmentAudioLive({double? volume, int? fadeInMs, int? fadeOutMs}) =>
      _eachActiveLive(
        (p, i) => p.setAudio(
          i,
          volume: volume,
          fadeInMs: fadeInMs,
          fadeOutMs: fadeOutMs,
        ),
      );

  /// Longest clip that may be played backwards (the reversed copy is rendered to a temporary file).
  static const maxReverseMs = 30000;

  bool reverseAllowed(Segment s) => s.reverse || s.lengthMs <= maxReverseMs;

  void setSpeed(double speed) => _eachActive((p, i) => p.setSpeed(i, speed));

  void setMuteFast(bool on) =>
      _apply(_project.copyWith(muteFast: on), action: EditAction.audio);

  void setSpeedRamp(double from, double to) =>
      _eachActive((p, i) => p.setSpeedRamp(i, from, to));

  void setReverse(bool on) => _eachActive(
    (p, i) => !on || reverseAllowed(p.segments[i]) ? p.setReverse(i, on) : p,
  );

  void setSegmentAudio({double? volume, int? fadeInMs, int? fadeOutMs}) =>
      _eachActive(
        (p, i) => p.setAudio(
          i,
          volume: volume,
          fadeInMs: fadeInMs,
          fadeOutMs: fadeOutMs,
        ),
        action: EditAction.audio,
      );

  /// Transition INTO the selected segment(s).
  void setTransition(Transition? t) =>
      _eachActive((p, i) => p.setTransition(i, t));

  void setAllTransitions(Transition? t) =>
      _apply(_project.setAllTransitions(t), action: EditAction.clip);

  void trimSelected({int? startMs, int? endMs}) => _apply(
    _project.trimSegment(selectedSegment, startMs: startMs, endMs: endMs),
    action: EditAction.clip,
  );

  /// Trim while a handle is being dragged: one undo step per drag (see [beginGesture]).
  void trimSegmentLive(int i, {int? startMs, int? endMs}) {
    selectedSegment = i;
    _apply(
      _project.trimSegment(i, startMs: startMs, endMs: endMs),
      record: false,
    );
  }

  void moveSelectedSegment(int delta) {
    final next = _project.moveSegment(selectedSegment, delta);
    if (!identical(next, _project)) {
      _apply(next, action: EditAction.clip);
      selectedSegment += delta;
    }
  }

  /// Drops every edit and goes back to the untouched source (still undoable).
  void resetProject() {
    final p = _project;
    selectedId = null;
    selectedSegment = 0;
    _outMs = 0;
    _apply(
      EditProject.fresh(
        sourceUri: p.sourceUri,
        name: p.name,
        durationMs: p.durationMs,
        frameW: p.frameW,
        frameH: p.frameH,
        sourceFps: p.sourceFps,
      ),
      action: EditAction.edit,
    );
  }

  void selectSegment(int i) {
    selectedSegment = i.clamp(0, _project.segments.length - 1);
    selectedId = null;
    notifyListeners();
  }

  void select(String? id) {
    selectedId = id;
    coverEditEnd = false;
    notifyListeners();
  }

  /// A region that moves has two rectangles; this says which one the panel and dragging edit.
  bool coverEditEnd = false;

  void setCoverEditEnd(bool v) {
    coverEditEnd = v;
    notifyListeners();
  }

  // ---- overlays -------------------------------------------------------------------------------

  int _idCounter = 0;
  String _newId(String p) =>
      '$p${DateTime.now().microsecondsSinceEpoch}_${_idCounter++}';

  /// Source times of an item added at the playhead for [len] ms. With the playhead at the end of the video
  /// (where it stops after playing) the item would have no length and never be seen: it starts a second
  /// earlier there.
  ({int start, int end}) _newSpan(int len) {
    final start = _project.outToSource(
      math.min(_outMs, math.max(0, _project.outDurationMs - 1000)),
    );
    // [len] of the finished video: over a stretch played 4 times faster, 3 s of the recording were gone
    // in under a second.
    final to = _project.outToSource(
      math.min(_outMs + len, _project.outDurationMs),
    );
    final end = to - start >= math.min(len, 500) ? to : start + len;
    return (
      start: start,
      end: math.max(start + 1, math.min(end, _project.durationMs)),
    );
  }

  /// Adds a marker so its TAKE lands on the playhead: the cue ring starts [cueMs] earlier,
  /// which is what lets the viewer see where the press is going to happen.
  void addMarker(
    MarkerType type, {
    required Color color,
    double thickness = 5,
  }) {
    final take = _newSpan(0).start;
    final cue = (take - MarkerTiming.cueMs).clamp(0, _project.durationMs);
    final spec = _defaultSpec(
      type,
      color,
      thickness,
    ).copyWith(number: type == MarkerType.number ? _project.nextStepNumber : 1);
    final item = MarkerItem(id: _newId('m'), spec: spec, cueStartMs: cue);
    _apply(_project.upsertMarker(item), action: EditAction.markers);
    selectedId = item.id;
    notifyListeners();
  }

  static MarkerSpec _defaultSpec(MarkerType t, Color color, double th) {
    switch (t) {
      case MarkerType.arrow:
        return MarkerSpec(
          type: t,
          color: color,
          thickness: th,
          x0: 0.72,
          y0: 0.62,
          x1: 0.52,
          y1: 0.48,
        );
      case MarkerType.circle:
        return MarkerSpec(
          type: t,
          color: color,
          thickness: th,
          x0: 0.3,
          y0: 0.44,
          x1: 0.7,
          y1: 0.56,
        );
      case MarkerType.rect:
        return MarkerSpec(
          type: t,
          color: color,
          thickness: th,
          x0: 0.3,
          y0: 0.44,
          x1: 0.7,
          y1: 0.56,
        );
      case MarkerType.pen:
        return MarkerSpec(
          type: t,
          color: color,
          thickness: th,
          points: const [
            0.3,
            0.55,
            0.38,
            0.57,
            0.46,
            0.55,
            0.54,
            0.57,
            0.62,
            0.55,
            0.7,
            0.57,
          ],
        );
      default:
        return MarkerSpec(
          type: t,
          color: color,
          thickness: th,
          x0: 0.5,
          y0: 0.5,
          x1: 0.5,
          y1: 0.5,
        );
    }
  }

  void updateMarker(MarkerItem m, {bool record = true}) =>
      _apply(_project.upsertMarker(m), record: record, action: EditAction.markers);

  /// [text]: the words a new text starts with, in the app language (the screen passes it).
  void addText({String text = 'Văn bản'}) {
    final at = _newSpan(3000);
    final item = TextItem(
      id: _newId('t'),
      text: text,
      startMs: at.start,
      endMs: at.end,
    );
    _apply(_project.upsertText(item), action: EditAction.text);
    selectedId = item.id;
    notifyListeners();
  }

  /// Adds one caption per cue (bottom of the frame, boxed), as ONE undoable step. Cues are in
  /// source time and are clamped to the clip; returns how many were added.
  int importSubtitles(
    List<SubtitleCue> cues, {
    String idPrefix = 'sub',
    bool replaceSamePrefix = false,
  }) {
    var p = _project;
    if (replaceSamePrefix) {
      p = p.copyWith(
        texts: p.texts.where((t) => !t.id.startsWith('${idPrefix}_')).toList(),
      );
    }
    var n = 0;
    final stamp = DateTime.now().microsecondsSinceEpoch;
    for (final cue in cues) {
      final start = cue.startMs.clamp(0, p.durationMs);
      final end = cue.endMs.clamp(0, p.durationMs);
      if (end - start < 100) continue;
      p = p.upsertText(
        TextPreset.subtitle.apply(
          TextItem(
            id: '${idPrefix}_${stamp}_${n++}',
            text: cue.text,
            startMs: start,
            endMs: end,
            y: 0.86,
          ),
        ),
      );
    }
    if (n > 0) {
      _apply(p, action: EditAction.captions);
      notifyListeners();
    }
    return n;
  }

  // ---- automatic captions (speech to text, on the device) --------------------------------------

  bool sttBusy = false;
  SttStatus? sttProgress;

  /// Why the last run made no captions: null (cancelled or fine), 'no_audio', 'no_speech', or a
  /// system message.
  String? sttError;

  /// How often the running job is asked for progress (tests make it 0).
  Duration sttPoll = const Duration(milliseconds: 400);

  /// Listens to the sound of the video (on the phone), cuts it into phrases and puts captions on the
  /// timeline as ONE undoable step, replacing the captions of an earlier automatic run. Returns how
  /// many captions were made (0 when cancelled or nothing was heard; see [sttError]).
  Future<int> generateCaptions(String lang) async {
    if (sttBusy) return 0;
    sttBusy = true;
    sttError = null;
    sttProgress = null;
    notifyListeners();
    try {
      final pieces = await _runStt(lang);
      if (pieces == null) return 0;
      final cues = layoutCaptions(pieces);
      if (cues.isEmpty) {
        sttError = 'no_speech';
        return 0;
      }
      return importSubtitles(cues, idPrefix: 'auto', replaceSamePrefix: true);
    } catch (e) {
      sttError = 'error';
      return 0;
    } finally {
      sttBusy = false;
      if (!_disposed) notifyListeners();
    }
  }

  /// Runs the on-device recogniser over the video's sound and returns the phrases it heard (each with
  /// its start / end), or null when it was cancelled or failed ([sttError] says why for a failure).
  /// How long the job may show no progress at all before it is given up (a phrase takes at most ~70 s).
  static Duration sttStallLimit = const Duration(minutes: 3);

  Future<List<SttPiece>?> _runStt(String lang) async {
    await native.sttStart(_project.sourceUri, lang);
    var lastKey = '';
    var lastMove = DateTime.now();
    while (true) {
      await Future<void>.delayed(sttPoll);
      if (_disposed) return null;
      final s = await native.sttStatus();
      // Another video's job took over (started from elsewhere): its words must never land here.
      if (s.uri.isNotEmpty && s.uri != _project.sourceUri) {
        sttError = 'error';
        return null;
      }
      sttProgress = s;
      notifyListeners();
      if (s.finished) break;
      // Nothing moved for too long (the recogniser hung): stop waiting and say so, instead of a
      // spinner that never ends and a caption tool that stays locked.
      final key = '${s.state}/${s.done}';
      if (key != lastKey) {
        lastKey = key;
        lastMove = DateTime.now();
      } else if (DateTime.now().difference(lastMove) > sttStallLimit) {
        await native.sttCancel();
        sttError = 'stalled';
        return null;
      }
    }
    final s = sttProgress!;
    if (s.state == 'cancelled') return null;
    if (s.state == 'error') {
      sttError = s.error.isEmpty ? 'error' : s.error;
      return null;
    }
    return s.pieces;
  }

  /// Id prefix of the caption item the automatic captions make; making them again replaces it.
  static const autoCaptionPrefix = 'autocap';

  /// Longest line (characters) that fits the frame at [style]'s size, from the renderer's own rule of
  /// thumb (a character is about 0.55 of the size wide) and 90 % of the 360 U frame.
  static int captionLineLength(CaptionStyle style) =>
      (324 / (style.sizeU * 0.55)).floor().clamp(12, 40);

  /// Automatic captions as caption lines: listens to the video, lays the phrases out as lines that
  /// fit the frame, gives each line its words with timing (shared by length, as the recogniser only
  /// times whole phrases), and shows them with [template]'s look (or the standard look), revealed
  /// word by word as the speech goes. One undo step; replaces the captions made this way before.
  /// Returns how many lines were made (0 when cancelled or nothing was heard; see [sttError]).
  Future<int> generateCaptionCues(String lang, {CaptionStyle? style}) async {
    if (sttBusy) return 0;
    sttBusy = true;
    sttError = null;
    sttProgress = null;
    notifyListeners();
    try {
      final pieces = await _runStt(lang);
      if (pieces == null) return 0;
      final look = style ?? CaptionStyle.standard;
      final dur = _project.durationMs;
      final lines = layoutCaptions(
        pieces,
        maxLine: captionLineLength(look),
        balance: true,
      );
      final cues = <CaptionCue>[];
      for (final l in lines) {
        final start = l.startMs.clamp(0, dur);
        final end = l.endMs.clamp(0, dur);
        if (end - start < 100 || l.text.trim().isEmpty) continue;
        cues.add(
          CaptionCue(
            text: l.text.trim(),
            startMs: start,
            endMs: end,
            words: CaptionCue.splitByLength(l.text, startMs: start, endMs: end),
          ),
        );
      }
      if (cues.isEmpty) {
        sttError = 'no_speech';
        return 0;
      }
      final item = TextItem(
        id: '${autoCaptionPrefix}_${DateTime.now().microsecondsSinceEpoch}',
        text: '',
        startMs: 0,
        endMs: math.max(1, dur),
        x: look.x,
        y: look.y,
        cues: cues,
        captionStyle: look,
      );
      final kept = _project.texts
          .where((t) => !t.id.startsWith('${autoCaptionPrefix}_'))
          .toList();
      _apply(
        _project.copyWith(texts: kept).upsertText(item),
        action: EditAction.captions,
      );
      selectedId = item.id;
      return cues.length;
    } catch (e) {
      sttError = 'error';
      return 0;
    } finally {
      sttBusy = false;
      if (!_disposed) notifyListeners();
    }
  }

  Future<void> cancelCaptions() => native.sttCancel();

  void updateText(TextItem t, {bool record = true}) =>
      _apply(_project.upsertText(t), record: record, action: EditAction.text);

  // ---- captions (progressive subtitles) -------------------------------------------------------

  /// Sets [cues] on [item] without the `Object?` cast at every call site. `null` turns captions off.
  TextItem withCues(TextItem item, List<CaptionCue>? cues) =>
      item.copyWith(cues: cues);

  /// Sets [style] on [item] without the `Object?` cast at every call site. `null` clears it.
  TextItem withCaptionStyle(TextItem item, CaptionStyle? style) =>
      item.copyWith(captionStyle: style);

  /// The selected text item, if one is selected.
  TextItem? get selectedTextItem =>
      _project.texts.where((t) => t.id == selectedId).firstOrNull;

  /// The text item captions are shown / edited on: the selected one when it carries cues, else the first
  /// that does. A selected plain text is not it: adding a line used to turn that title into a caption, and
  /// its words were gone from the video.
  TextItem? get captionItem =>
      _project.texts
          .where((t) => t.id == selectedId && t.cues != null)
          .firstOrNull ??
      _project.texts.where((t) => t.cues != null).firstOrNull;

  TextItem _newCaptionItem() => TextItem(
    id: _newId('cap'),
    text: '',
    startMs: 0,
    endMs: math.max(1, _project.durationMs),
    y: 0.85,
    cues: const [],
    captionStyle: CaptionStyle.standard,
  );

  static int _byStart(CaptionCue a, CaptionCue b) =>
      a.startMs.compareTo(b.startMs);

  /// Adds a cue at the playhead (3 s by default) to [on], or to the current caption item.
  /// Creates a caption item when there is none.
  void addCue({CaptionCue? cue, TextItem? on, String text = 'Câu mới'}) {
    final item = on ?? captionItem ?? _newCaptionItem();
    final dur = _project.durationMs;
    final start = _newSpan(3000).start.clamp(0, dur <= 0 ? 0 : dur - 1);
    final from = cue?.startMs ?? start;
    final to = cue?.endMs ?? math.min(dur, start + 3000);
    final added =
        cue ??
        CaptionCue(
          text: text,
          startMs: from,
          endMs: to <= from ? from + 1 : to,
        );
    selectedId = item.id;
    updateText(withCues(item, [...?item.cues, added]..sort(_byStart)));
  }

  /// Adds the lines of a subtitle file (SRT) to the caption item as caption lines, creating the item
  /// when there is none. Lines shorter than 100 ms are dropped, times are clamped to the video.
  /// Returns how many lines were added. Word timings are not in an SRT: the words of a line share its
  /// time equally when it is revealed.
  int importCaptionCues(List<SubtitleCue> lines, {TextItem? on}) {
    final dur = _project.durationMs;
    final added = <CaptionCue>[];
    for (final l in lines) {
      final start = l.startMs.clamp(0, dur);
      final end = l.endMs.clamp(0, dur);
      if (end - start < 100 || l.text.trim().isEmpty) continue;
      added.add(CaptionCue(text: l.text.trim(), startMs: start, endMs: end));
    }
    if (added.isEmpty) return 0;
    final item = on ?? captionItem ?? _newCaptionItem();
    selectedId = item.id;
    updateText(withCues(item, [...?item.cues, ...added]..sort(_byStart)));
    return added.length;
  }

  /// Replaces cue [index] of [on] (or the current caption item).
  void updateCue(int index, CaptionCue cue, {TextItem? on}) {
    final item = on ?? captionItem;
    final cues = item?.cues;
    if (item == null || cues == null || index < 0 || index >= cues.length) {
      return;
    }
    final next = [...cues]..[index] = cue;
    updateText(withCues(item, next..sort(_byStart)));
  }

  /// Removes cue [index] of [on] (or the current caption item).
  void removeCue(int index, {TextItem? on}) {
    final item = on ?? captionItem;
    final cues = item?.cues;
    if (item == null || cues == null || index < 0 || index >= cues.length) {
      return;
    }
    updateText(withCues(item, [...cues]..removeAt(index)));
  }

  /// Replaces the cue list of the caption item. Empty keeps captions on (nothing shows);
  /// `null` turns them off (Phase 1 look). Used by the caption panel.
  void setCues(List<CaptionCue>? cues, {TextItem? on}) {
    final item = on ?? captionItem ?? _newCaptionItem();
    selectedId = item.id;
    updateText(withCues(item, cues));
  }

  /// Turns captions off. A caption item made only for subtitles (no text of its own) goes away, so
  /// turning captions off leaves nothing behind; a text item that also carries cues keeps its text.
  void turnOffCaptions({TextItem? on}) {
    final item = on ?? captionItem;
    if (item == null) return;
    if (item.text.isEmpty) {
      if (selectedId == item.id) selectedId = null;
      _apply(_project.removeOverlay(item.id), action: EditAction.captions);
    } else {
      setCues(null, on: item);
    }
  }

  /// Style of the caption text (font, colour, position, reveal mode).
  ///
  /// The item's own `x` / `y` are what the preview and the export place the caption by (so dragging it
  /// on the stage works); a style with a position moves the item there. [record] false is for the
  /// frames of a slider drag (see [beginGesture] / [flush]).
  void setCaptionStyle(
    CaptionStyle? style, {
    TextItem? on,
    bool record = true,
  }) {
    final item = on ?? captionItem;
    if (item == null) return;
    var next = withCaptionStyle(item, style);
    if (style != null) next = next.copyWith(x: style.x, y: style.y);
    updateText(next, record: record);
  }

  void addCover([CoverStyle style = CoverStyle.solid]) {
    final at = _newSpan(3000);
    // A spotlight needs a window you can see into; the others start as a strip over one line of text.
    final spot = style == CoverStyle.spotlight;
    final item = CoverItem(
      id: _newId('c'),
      style: style,
      y0: spot ? 0.35 : 0.45,
      y1: spot ? 0.65 : 0.55,
      startMs: at.start,
      endMs: at.end,
    );
    _apply(_project.upsertCover(item), action: EditAction.text);
    selectedId = item.id;
    notifyListeners();
  }

  void updateCover(CoverItem c, {bool record = true}) =>
      _apply(_project.upsertCover(c), record: record, action: EditAction.text);

  void addZoom() {
    final at = _newSpan(2500);
    final item = ZoomItem(
      id: _newId('z'),
      startMs: at.start,
      endMs: at.end,
    );
    _apply(_project.upsertZoom(item), action: EditAction.clip);
    selectedId = item.id;
    notifyListeners();
  }

  // ---- one item, less work ----------------------------------------------------------------------

  /// True when the selected item can be copied. Not a caption track (one per video), a zoom (two at the
  /// same time make no sense), music or a video in the corner.
  bool get canDuplicateSelected {
    final id = selectedId;
    return id != null &&
        (_project.markers.any((e) => e.id == id) ||
            _project.texts.any((e) => e.id == id && e.cues == null) ||
            _project.covers.any((e) => e.id == id) ||
            _project.images.any((e) => e.id == id) ||
            _project.shapes.any((e) => e.id == id));
  }

  /// A copy of the selected item, selected. With the playhead on the item the copy shows at the same time,
  /// a little lower so both can be seen; elsewhere it starts at the playhead.
  void duplicateSelectedOverlay() {
    if (!canDuplicateSelected) return;
    final id = selectedId!;
    final p = _project;
    final now = sourceMs;
    ({int start, int end, double dy}) place(int start, int end, double low) {
      if (now >= start && now <= end) {
        return (start: start, end: end, dy: low + 0.06 <= 0.98 ? 0.06 : -0.06);
      }
      final at = _newSpan(end - start);
      return (start: at.start, end: at.end, dy: 0);
    }

    double y(double v, double dy) => (v + dy).clamp(0.0, 1.0);
    EditProject? next;
    late String copy;
    // Through the saved form: every property comes along, also ones added later.
    for (final m in p.markers.where((e) => e.id == id)) {
      copy = _newId('m');
      final s = m.spec;
      // A pen stroke is its points; the other kinds are their two corners. One shift for the whole mark,
      // not limited per point: near an edge that squashed it.
      final ys = s.type == MarkerType.pen
          ? [for (final (i, v) in s.points.indexed) if (i.isOdd) v]
          : [s.y0, s.y1];
      final at = place(m.cueStartMs, m.endMs, ys.fold(0.0, math.max));
      // A copy made by hand is not a touch that was heard.
      final json = m.toJson()
        ..remove('source')
        ..remove('estimated')
        ..remove('touchMs')
        ..['id'] = copy;
      next = p.upsertMarker(
        MarkerItem.fromJson(json).copyWith(
          // Away from the item the press itself lands on the playhead, as for a new mark.
          cueStartMs: at.dy != 0
              ? at.start
              : math.max(0, at.start - MarkerTiming.cueMs),
          spec: s.copyWith(
            y0: s.y0 + at.dy,
            y1: s.y1 + at.dy,
            points: [
              for (final (i, v) in s.points.indexed) i.isOdd ? v + at.dy : v,
            ],
            number: s.type == MarkerType.number ? p.nextStepNumber : s.number,
          ),
        ),
      );
    }
    for (final e in p.texts.where((e) => e.id == id)) {
      copy = _newId('t');
      final at = place(e.startMs, e.endMs, e.y);
      next = p.upsertText(
        TextItem.fromJson(e.toJson()..['id'] = copy).copyWith(
          startMs: at.start,
          endMs: at.end,
          y: y(e.y, at.dy),
        ),
      );
    }
    for (final e in p.covers.where((e) => e.id == id)) {
      copy = _newId('c');
      final low = math.max(e.y1, e.end?.bottom ?? 0);
      final at = place(e.startMs, e.endMs, low);
      // Moved up only as far as it stays inside the picture, so its size is kept.
      final dy = math.max(at.dy, -math.min(e.y0, e.end?.top ?? 1));
      next = p.upsertCover(
        CoverItem.fromJson(e.toJson()..['id'] = copy).copyWith(
          startMs: at.start,
          endMs: at.end,
          y0: e.y0 + dy,
          y1: e.y1 + dy,
          end: e.end?.shift(Offset(0, dy)),
        ),
      );
    }
    for (final e in p.images.where((e) => e.id == id)) {
      copy = _newId('i');
      final at = place(e.startMs, e.endMs, e.y);
      next = p.upsertImage(
        ImageItem.fromJson(e.toJson()..['id'] = copy).copyWith(
          startMs: at.start,
          endMs: at.end,
          y: y(e.y, at.dy),
        ),
      );
    }
    for (final e in p.shapes.where((e) => e.id == id)) {
      copy = _newId('s');
      final at = place(e.startMs, e.endMs, e.y);
      next = p.upsertShape(
        ShapeItem.fromJson(e.toJson()..['id'] = copy).copyWith(
          startMs: at.start,
          endMs: at.end,
          y: y(e.y, at.dy),
        ),
      );
    }
    if (next == null) return;
    selectedId = copy;
    _apply(next, action: EditAction.edit);
  }

  /// The plain texts (not captions) other than [t].
  int otherTexts(TextItem t) =>
      _project.texts.where((e) => e.id != t.id && e.cues == null).length;

  /// Every plain text gets the look of [t] (font, colour, size, outline, box, shadow, effect), in one undo
  /// step. Words, place, time and motion stay.
  void applyTextLookToAll(TextItem t) => _apply(
    _project.copyWith(
      texts: [
        for (final e in _project.texts)
          e.cues != null || e.id == t.id
              ? e
              : e.copyWith(
                  color: t.color,
                  sizeU: t.sizeU,
                  bold: t.bold,
                  font: t.font,
                  outline: t.outline,
                  box: t.box,
                  shadow: t.shadow,
                  align: t.align,
                  opacity: t.opacity,
                  fx: t.fx,
                ),
      ],
    ),
    action: EditAction.text,
  );

  /// True when the step marks, in the order they appear, are not 1, 2, 3 (one was deleted or added between).
  bool get stepsOutOfOrder =>
      !identical(AutoDirector.renumberSteps(_project), _project);

  /// Step marks become 1, 2, 3 again, with their captions.
  void renumberSteps() => _apply(
    AutoDirector.renumberSteps(_project),
    action: EditAction.markers,
  );

  void updateZoom(ZoomItem z, {bool record = true}) =>
      _apply(_project.upsertZoom(z), record: record, action: EditAction.clip);

  void deleteSelectedOverlay() {
    final id = selectedId;
    if (id == null) return;
    selectedId = null;
    // Deleted by hand: not something the review panel should offer to turn back on.
    _turnedOff.remove(id);
    final mark = _project.markers.where((m) => m.id == id).firstOrNull;
    _apply(
      mark != null
          ? AutoDirector.withoutMark(_project, mark).$1
          : _project.removeOverlay(id),
      action: EditAction.edit,
    );
  }

  /// Zooms in on what mark [id] points at while it shows. False when a zoom is already there.
  bool zoomOnMark(String id) {
    final m = _project.markers.where((e) => e.id == id).firstOrNull;
    if (m == null) return false;
    final z = AutoDirector.zoomOnMark(_project, m, directorOptions);
    if (z == null) return false;
    _apply(_project.upsertZoom(z), action: EditAction.clip);
    return true;
  }

  /// Start and end (source time) of the selected item that shows for a while: text, cover, zoom, picture
  /// or shape. Null for anything else.
  ({int start, int end})? get selectedSpan {
    final id = selectedId;
    for (final e in _project.texts) {
      if (e.id == id && e.cues == null) return (start: e.startMs, end: e.endMs);
    }
    for (final e in _project.covers) {
      if (e.id == id) return (start: e.startMs, end: e.endMs);
    }
    for (final e in _project.zooms) {
      if (e.id == id) return (start: e.startMs, end: e.endMs);
    }
    for (final e in _project.images) {
      if (e.id == id) return (start: e.startMs, end: e.endMs);
    }
    for (final e in _project.shapes) {
      if (e.id == id) return (start: e.startMs, end: e.endMs);
    }
    return null;
  }

  /// The selected item starts ([start]) or ends where the playhead is. False when that leaves (nearly)
  /// nothing of it.
  bool setEdgeAtPlayhead({required bool start}) {
    final span = selectedSpan;
    if (span == null) return false;
    final at = sourceMs;
    final a = start ? at : span.start;
    final b = start ? span.end : at;
    final zoom = _project.zooms.where((e) => e.id == selectedId).firstOrNull;
    if (b - a < (zoom != null ? 800 : 300)) return false;
    final id = selectedId;
    if (zoom != null) {
      _apply(
        _project.upsertZoom(zoom.copyWith(startMs: a, endMs: b)),
        action: EditAction.clip,
      );
      return true;
    }
    _apply(
      _project.copyWith(
        texts: [
          for (final e in _project.texts)
            e.id == id ? e.copyWith(startMs: a, endMs: b) : e,
        ],
        covers: [
          for (final e in _project.covers)
            e.id == id ? e.copyWith(startMs: a, endMs: b) : e,
        ],
        images: [
          for (final e in _project.images)
            e.id == id ? e.copyWith(startMs: a, endMs: b) : e,
        ],
        shapes: [
          for (final e in _project.shapes)
            e.id == id ? e.copyWith(startMs: a, endMs: b) : e,
        ],
      ),
      action: EditAction.text,
    );
    return true;
  }

  // ---- a part of the video, from one moment to another ------------------------------------------

  int? _rangeFrom;

  /// Where the part being picked starts (time in the finished video), or null. Any other edit forgets it:
  /// the times after it are not the same any more.
  int? get rangeFrom => _rangeFrom;

  void startRange() {
    _rangeFrom = _outMs;
    notifyListeners();
  }

  void clearRange() {
    _rangeFrom = null;
    notifyListeners();
  }

  /// The picked part in order of time: from [rangeFrom] to the playhead. Null when it is too short.
  ({int from, int to})? get range {
    final a = _rangeFrom;
    if (a == null || (_outMs - a).abs() < EditProject.minSegmentMs) return null;
    return (from: math.min(a, _outMs), to: math.max(a, _outMs));
  }

  /// Cuts the picked part out of its clips and hands the clips it is made of to [change], all as one undo
  /// step. False when there is nothing to do there.
  bool _onRange(EditProject Function(EditProject p, Set<int> clips) change) {
    final r = range;
    if (r == null) return false;
    final p = _project.splitAtOut(r.to).splitAtOut(r.from);
    final starts = p.segmentOutStarts;
    // A cut too close to one that is there is not made: a clip belongs to the part when its middle does.
    final clips = {
      for (var i = 0; i < p.segments.length; i++)
        if (starts[i] + p.segments[i].outLengthMs / 2 > r.from &&
            starts[i] + p.segments[i].outLengthMs / 2 < r.to)
          i,
    };
    if (clips.isEmpty) return false;
    final next = change(p, clips);
    if (identical(next, p)) return false;
    multiSelected.clear();
    _apply(next, action: EditAction.clip);
    selectedSegment = clips.first.clamp(0, _project.segments.length - 1);
    seekOut(r.from);
    return true;
  }

  bool deleteRange() => _onRange(
    (p, clips) => clips.length < p.segments.length ? p.deleteSegments(clips) : p,
  );

  bool speedRange(double speed) => _onRange((p, clips) {
    var out = p;
    for (final i in clips) {
      out = out.setSpeed(i, speed);
    }
    return out;
  });

  bool muteRange() => _onRange(
    (p, clips) => p.copyWith(
      segments: [
        for (var i = 0; i < p.segments.length; i++)
          clips.contains(i) ? p.segments[i].copyWith(volume: 0) : p.segments[i],
      ],
    ),
  );

  /// A drag/slider gesture is many updates: one undo step, recorded with its first change. A touch that
  /// changes nothing leaves the history alone (it used to add an empty step and wipe Redo).
  void beginGesture() => _gesturePending = true;

  bool _gesturePending = false;

  /// Puts a saved style on this edit as one undoable step.
  void applyTemplate(ProjectTemplate t) {
    _apply(t.applyTo(_project, newId: () => _newId('tpl')), action: EditAction.template);
  }

  // ---- picture look (rotate, crop, output shape, colour) --------------------------------------

  PictureLook get look => _project.look;

  /// Size of the picture after rotation (where markers, covers and zoom live), in source pixels.
  Size get pictureSize => look.pictureSize(_project.frameW, _project.frameH);

  /// Size of the output frame (where text, images and shapes live), in source pixels.
  Size get outFrameSize => look.outputSize(_project.frameW, _project.frameH);

  void setLook(PictureLook l, {bool record = true}) =>
      _apply(_project.copyWith(look: l), record: record, action: EditAction.look);

  void rotate90() =>
      setLook(look.copyWith(rotation: (look.rotation + 90) % 360));

  /// Free turn (degrees clockwise, -45..45) on top of the 90° steps.
  void setTilt(double degrees, {bool record = true}) =>
      setLook(look.copyWith(tilt: degrees.clamp(-45.0, 45.0)), record: record);

  /// Crop in fractions of the rotated picture; kept at least 10 % wide/high and inside the picture.
  void setCrop(Rect r, {bool record = true}) {
    const minSide = 0.1;
    final l = r.left.clamp(0.0, 1 - minSide);
    final t = r.top.clamp(0.0, 1 - minSide);
    final rr = r.right.clamp(l + minSide, 1.0);
    final b = r.bottom.clamp(t + minSide, 1.0);
    setLook(look.copyWith(crop: Rect.fromLTRB(l, t, rr, b)), record: record);
  }

  void setAspect(OutAspect a) => setLook(look.copyWith(aspect: a));
  void setFill(bool fill) => setLook(look.copyWith(fill: fill));

  void setColor(ColorLook c, {bool record = true}) =>
      setLook(look.copyWith(color: c), record: record);

  // ---- images, shapes, picture-in-picture -----------------------------------------------------

  Future<bool> addImageFromPhone() async {
    final m = await native.pickMedia('image');
    if (m == null || _disposed) return false;
    final at = _newSpan(3000);
    final item = ImageItem(
      id: _newId('i'),
      path: m.path,
      name: m.name,
      pxW: m.width,
      pxH: m.height,
      startMs: at.start,
      endMs: at.end,
    );
    _apply(_project.upsertImage(item), action: EditAction.text);
    selectedId = item.id;
    notifyListeners();
    return true;
  }

  void updateImage(ImageItem i, {bool record = true}) =>
      _apply(_project.upsertImage(i), record: record, action: EditAction.text);

  /// A point in picture fractions as output-frame fractions (crop and shape included).
  Offset _pictureToOutput(Offset p) {
    final l = _project.look;
    final r = l.pictureRectInOutput(_project.frameW, _project.frameH);
    final c = l.crop;
    final u = (p.dx - c.left) / c.width;
    final v = (p.dy - c.top) / c.height;
    return Offset(r.left + u * r.width, r.top + v * r.height);
  }

  /// [bubbleText]: the words a new speech bubble starts with, in the app language.
  void addShape(ShapeKind kind, {String bubbleText = 'Nhấn vào đây'}) {
    final at = _newSpan(3000);
    final s = at.start;
    var x = 0.5, y = 0.5, tailX = -0.15, tailY = 0.18;
    if (kind == ShapeKind.bubble) {
      // A callout opens next to the marker that is showing, its tail pointing at it.
      final m = _project.markers
          .where((m) => s >= m.cueStartMs && s <= m.endMs)
          .firstOrNull;
      if (m != null) {
        final a = _pictureToOutput(Offset(m.spec.anchor.x, m.spec.anchor.y));
        final bx = a.dx.clamp(0.25, 0.75);
        final by = a.dy > 0.3 ? a.dy - 0.16 : a.dy + 0.16;
        x = bx;
        y = by.clamp(0.08, 0.92);
        tailX = a.dx - x;
        tailY = a.dy - y;
      }
    }
    final item = ShapeItem(
      x: x,
      y: y,
      tailX: tailX,
      tailY: tailY,
      id: _newId('s'),
      kind: kind,
      w: kind == ShapeKind.line || kind == ShapeKind.arrow ? 0.3 : 0.4,
      h: kind == ShapeKind.bubble
          ? 0.1
          : kind == ShapeKind.line || kind == ShapeKind.arrow
          ? 0.12
          : 0.18,
      text: kind == ShapeKind.bubble ? bubbleText : '',
      startMs: at.start,
      endMs: at.end,
    );
    _apply(_project.upsertShape(item), action: EditAction.text);
    selectedId = item.id;
    notifyListeners();
  }

  void updateShape(ShapeItem i, {bool record = true}) =>
      _apply(_project.upsertShape(i), record: record, action: EditAction.text);

  Future<bool> addPipFromPhone() async {
    final m = await native.pickMedia('visual');
    if (m == null || _disposed) return false;
    final item = PipItem(
      id: _newId('p'),
      path: m.path,
      name: m.name,
      isVideo: m.isVideo,
      fileMs: m.isVideo ? m.durationMs : 0,
      pxW: m.width,
      pxH: m.height,
      startOutMs: _outMs,
      durMs: m.isVideo ? m.durationMs.clamp(500, maxPipMs) : 4000,
    );
    _apply(_project.upsertPip(item), action: EditAction.clip);
    selectedId = item.id;
    notifyListeners();
    return true;
  }

  /// Longest picture-in-picture video (its frames are sampled before the export).
  static const maxPipMs = 30000;

  void updatePip(PipItem p, {bool record = true}) =>
      _apply(_project.upsertPip(p), record: record, action: EditAction.clip);

  // ---- music and voice-over -------------------------------------------------------------------

  Future<bool> addMusicFromPhone() async {
    final m = await native.pickMedia('audio');
    if (m == null || _disposed) return false;
    final t = AudioTrack(
      id: _newId('a'),
      kind: AudioKind.music,
      path: m.path,
      name: m.name,
      fileMs: m.durationMs,
      startOutMs: 0,
      volume: 0.6,
      fadeOutMs: 800,
      loop: true,
    );
    _apply(_project.upsertAudio(t), action: EditAction.audio);
    selectedId = t.id;
    notifyListeners();
    return true;
  }

  void updateAudio(AudioTrack a, {bool record = true}) =>
      _apply(_project.upsertAudio(a), record: record, action: EditAction.audio);

  /// Voice-over tracks that are being processed (the panel shows a spinner for them).
  final Set<String> voiceBusy = {};

  /// Set when the last voice processing failed (cleared by the next try).
  bool voiceFxFailed = false;

  /// Applies a voice effect and/or noise reduction to a voice-over, ONCE: the processed file replaces
  /// the original in the preview and in the export, and the original stays to go back to. The whole
  /// change is one undo step, made when the file is ready. Returns false when nothing was changed.
  Future<bool> setVoiceFx(String id, {VoiceFx? fx, Denoise? denoise}) async {
    final cur = _project.audioTracks.where((a) => a.id == id).firstOrNull;
    if (cur == null || cur.kind != AudioKind.voice) return false;
    final nextFx = fx ?? cur.fx;
    final nextDn = denoise ?? cur.denoise;
    if (nextFx == cur.fx && nextDn == cur.denoise) return true;
    if (nextFx == VoiceFx.none && nextDn == Denoise.off) {
      updateAudio(
        cur.copyWith(fx: VoiceFx.none, denoise: Denoise.off, fxPath: null),
      );
      return true;
    }
    if (voiceBusy.contains(id)) return false;
    voiceBusy.add(id);
    voiceFxFailed = false;
    notifyListeners();
    try {
      final file = await native.processVoice(
        cur.path,
        nextFx.name,
        nextDn.name,
      );
      if (_disposed) return false;
      final now = _project.audioTracks.where((a) => a.id == id).firstOrNull;
      if (now == null) return false;
      updateAudio(now.copyWith(fx: nextFx, denoise: nextDn, fxPath: file));
      return true;
    } catch (_) {
      voiceFxFailed = true;
      return false;
    } finally {
      voiceBusy.remove(id);
      if (!_disposed) notifyListeners();
    }
  }

  bool recordingVoice = false;
  int _voiceStartOut = 0;

  /// True while the phone's speech engine is turning text into a voice-over.
  bool speaking = false;

  /// Why the last text-to-speech failed (`tts_unavailable`, `tts_no_lang`, `tts_failed`), or null.
  String? speechError;

  /// Text to speech: [text] is read by the phone's own voice in [lang] and put on the timeline as a
  /// voice-over at the playhead (one undo step). It is an ordinary voice track afterwards: music
  /// ducks under it, it has volume / fades / voice effects, and preview and export play the same file.
  Future<bool> addSpokenVoice(
    String text, {
    required String lang,
    double rate = 1,
  }) async {
    final clean = text.trim();
    if (clean.isEmpty || speaking) return false;
    speaking = true;
    speechError = null;
    final at = _outMs;
    notifyListeners();
    try {
      final r = await native.speakToFile(clean, lang: lang, rate: rate);
      if (_disposed) return false;
      final t = AudioTrack(
        id: _newId('a'),
        kind: AudioKind.voice,
        path: r.path,
        name: clean.length > 32 ? '${clean.substring(0, 32)}…' : clean,
        fileMs: r.durationMs,
        startOutMs: at,
      );
      _apply(_project.upsertAudio(t), action: EditAction.audio);
      selectedId = t.id;
      return true;
    } on PlatformException catch (e) {
      speechError = e.code;
      return false;
    } catch (_) {
      speechError = 'tts_failed';
      return false;
    } finally {
      speaking = false;
      if (!_disposed) notifyListeners();
    }
  }

  /// The words a voice-over could read at the playhead: the selected text, else the caption shown now.
  String get textToSpeak {
    final sel = _project.texts.where((e) => e.id == selectedId).firstOrNull;
    if (sel != null) return sel.text;
    final src = _project.outToSource(_outMs);
    for (final t in _project.texts) {
      final cue = t.cues?.where((c) => c.isActiveAt(src)).firstOrNull;
      if (cue != null) return cue.text;
      if (t.cues == null && src >= t.startMs && src < t.endMs) return t.text;
    }
    return '';
  }

  /// Starts recording the voice-over at the playhead. The caller starts playback (the video plays
  /// while the person speaks).
  Future<void> startVoice() async {
    if (recordingVoice) return;
    _voiceStartOut = _outMs;
    await native.startVoice();
    recordingVoice = true;
    notifyListeners();
  }

  /// Stops the voice-over and puts it on the timeline where it started.
  Future<void> stopVoice() async {
    if (!recordingVoice) return;
    recordingVoice = false;
    final r = await native.stopVoice();
    if (_disposed) return;
    if (r != null && r.durationMs > 300) {
      final t = AudioTrack(
        id: _newId('a'),
        kind: AudioKind.voice,
        path: r.path,
        name: 'Voice',
        fileMs: r.durationMs,
        startOutMs: _voiceStartOut,
      );
      _apply(_project.upsertAudio(t), action: EditAction.audio);
      selectedId = t.id;
    }
    notifyListeners();
  }

  /// Evens out the volume of the selected segment(s) to a common loudness (-16 dBFS RMS), where the
  /// segment has sound. Returns false when there is nothing to measure.
  Future<bool> normalizeSelectedVolume() async {
    // Measure first (one native call per segment), then put the gains on the project as it is at the
    // end: taking it before the waits overwrote an edit made meanwhile (audit 22/12 Flutter #7).
    final src = _project;
    final gains = <({int i, int startMs, int endMs, double gain})>[];
    for (final i in activeSegments) {
      final s = src.segments[i];
      if (s.isStill || s.reverse) continue;
      final db = await native.loudness(src.sourceUri, s.startMs, s.endMs);
      if (db == null) continue;
      final gain = math.pow(10, (-16 - db) / 20).toDouble();
      gains.add((i: i, startMs: s.startMs, endMs: s.endMs, gain: gain.clamp(0.1, 2.0)));
    }
    if (gains.isEmpty || _disposed) return false;
    var next = _project;
    for (final g in gains) {
      // Only where the segment is still the one measured (not cut or moved meanwhile).
      if (g.i >= next.segments.length) continue;
      final now = next.segments[g.i];
      if (now.startMs != g.startMs || now.endMs != g.endMs) continue;
      next = next.setAudio(g.i, volume: g.gain);
    }
    _apply(next, action: EditAction.audio);
    return true;
  }

  /// Most pictures kept per cache. Every keystroke in a text, or step of a colour/size slider, makes a
  /// new key; without a bound the PNGs of a long session pile up in memory.
  static const imageCacheMax = 48;

  /// [map]'s entry for [key], building it on a miss; the oldest-used entry goes when over the bound.
  /// A failed build is dropped so the next call tries again.
  @visibleForTesting
  static Future<V> cachedRender<K, V>(
    Map<K, Future<V>> map,
    K key,
    Future<V> Function() build,
  ) {
    var f = map.remove(key);
    if (f == null) {
      final built = f = build();
      built.then<void>(
        (_) {},
        onError: (Object _) {
          if (identical(map[key], built)) map.remove(key);
        },
      );
    }
    map[key] = f;
    while (map.length > imageCacheMax) {
      map.remove(map.keys.first);
    }
    return f;
  }

  // ---- overlay images rendered natively (shapes) ----------------------------------------------

  final Map<String, Future<RenderedImage>> _shapeImages = {};

  Future<RenderedImage> shapeImage(ShapeItem s) {
    final o = outFrameSize;
    final key = '${s.lookKey}|${o.width}x${o.height}';
    return cachedRender(_shapeImages, key, () async {
      final r = await native.renderShape(
        s.toNative(),
        o.width.round(),
        o.height.round(),
      );
      return RenderedImage(r.png, r.w.toDouble(), r.h.toDouble());
    });
  }

  // ---- rendered overlay images (native, cached) -----------------------------------------------

  final Map<(MarkerSpec, int), Future<RenderedImage>> _markerImages = {};
  final Map<String, Future<RenderedImage>> _textImages = {};
  final Map<String, Future<RenderedImage>> _coverImages = {};

  /// Marker body at the project's frame size; the bitmap is a square centred on the anchor.
  Future<RenderedImage> markerImage(MarkerSpec spec, [int phase = 0]) {
    // Geometry does not change the bitmap's look but does change its size, so key on all of it;
    // [phase] picks one step of the water loop (see MarkerTiming.phaseIndex).
    return cachedRender(_markerImages, (spec, phase), () async {
      final pic = _project.pictureDims;
      final r = await native.renderMarker(
        spec,
        pic.w,
        pic.h,
        phaseMs: phase * MarkerTiming.phaseStepMs,
      );
      return RenderedImage(r.png, r.half * 2, r.half * 2);
    });
  }

  Future<RenderedImage> textImage(TextItem t) {
    // Text lives in the OUTPUT frame, so its size follows the output width (crop and aspect included).
    final o = outFrameSize;
    final key = '${t.lookKey}|${o.width}';
    return cachedRender(_textImages, key, () async {
      final r = await native.renderText(t.toNative(), o.width.round());
      return RenderedImage(r.png, r.w.toDouble(), r.h.toDouble());
    });
  }

  // Small LRU: a caption changes picture only when the active cue changes, so a few entries are plenty.
  static const _cueCacheMax = 12;

  /// A reveal is redrawn at most every this many ms of playhead time.
  static const cueRevealStepMs = 50;
  final Map<String, Future<RenderedImage>> _cueImages = {};

  /// The picture of the cue showing at [sourceMs] for [t], or null when no cue is active.
  Future<RenderedImage?> cueImage(TextItem t, int sourceMs) async {
    final cues = t.cues;
    if (cues == null) return null;
    final i = cues.indexWhere((e) => e.isActiveAt(sourceMs));
    if (i < 0) return null;
    final cue = cues[i];
    final style = t.captionStyle;
    final w = outFrameSize.width.round();
    // Without a reveal the picture is the same whatever the time, so it is not part of the key.
    final reveals =
        (style?.revealMode ?? const CaptionStyle().revealMode) !=
        RevealMode.none;
    final step = reveals ? sourceMs ~/ cueRevealStepMs * cueRevealStepMs : null;
    final key = '${style?.toJson()}|${cue.toJson()}|$w|$step';
    var f = _cueImages.remove(key);
    f ??= () async {
      final r = await native.renderCue(
        cue.toJson(),
        style?.toJson(),
        w,
        timeMs: step,
      );
      return RenderedImage(r.png, r.w.toDouble(), r.h.toDouble());
    }();
    _cueImages[key] = f;
    while (_cueImages.length > _cueCacheMax) {
      _cueImages.remove(_cueImages.keys.first);
    }
    try {
      return await f;
    } catch (_) {
      _cueImages.remove(key);
      return null;
    }
  }

  Future<RenderedImage> coverImage(CoverItem c) {
    final key = '${c.x1 - c.x0}|${c.y1 - c.y0}|${c.color.toARGB32()}';
    return cachedRender(_coverImages, key, () async {
      final pic = _project.pictureDims;
      final r = await native.renderCover(c.toNative(), pic.w, pic.h);
      return RenderedImage(r.png, r.w.toDouble(), r.h.toDouble());
    });
  }

  // ---- export ---------------------------------------------------------------------------------

  /// Height of the exported frame for [q], or 0 to keep the output frame as it is. The "p" figure is the
  /// short side of the OUTPUT frame (after crop and shape), never upscaled.
  int outHeightFor(ExportQuality q) {
    final o = _project.outDims;
    final (w, h) = ExportPlanner.sizeFor(o.w, o.h, q);
    return (w == o.w && h == o.h) ? 0 : h;
  }

  /// Size, bitrate and file-size estimate for [q] (and an optional cap on the file size).
  ExportPlan planFor(ExportQuality q, {int? maxBytes}) {
    final o = _project.outDims;
    return ExportPlanner.plan(
      frameW: o.w,
      frameH: o.h,
      durationMs: _project.outDurationMs,
      quality: q,
      maxBytes: maxBytes,
      hasAudio: true,
      sourceFps: _project.sourceFps,
    );
  }

  Future<void> startExport(
    ExportQuality q, {
    bool gif = false,
    int? maxBytes,
  }) async {
    final plan = planFor(q, maxBytes: maxBytes);
    final height = outHeightFor(q);
    exportState = const ExportState(phase: ExportPhase.running);
    notifyListeners();
    await flush();
    // Written once and then copied to the gallery: twice the size. Said now, not after minutes of work.
    final need = plan.bitrate / 8 * _project.outDurationMs / 1000;
    final free = await native.freeSpace().catchError((_) => -1);
    if (free >= 0 && free < need * 1.2) {
      exportState = const ExportState(
        phase: ExportPhase.error,
        errorCode: 'save_failed',
      );
      notifyListeners();
      return;
    }
    try {
      await native.startExport(
        _project.toExportMap(
          outHeight: height,
          bitrate: plan.bitrate,
          gif: gif,
        ),
      );
    } catch (e) {
      exportState = const ExportState(
        phase: ExportPhase.error,
        errorCode: 'start_failed',
      );
      notifyListeners();
    }
  }

  Future<void> cancelExport() async {
    await native.cancelExport();
    exportState = const ExportState();
    notifyListeners();
  }

  void dismissExport() {
    exportState = const ExportState();
    notifyListeners();
  }

  void _onEvent(RecEvent e) {
    if (_disposed) return;
    switch (e) {
      case ExportProgressEvent():
        if (exportState.phase == ExportPhase.running) {
          exportState = ExportState(
            phase: ExportPhase.running,
            progress: e.value,
          );
          notifyListeners();
        }
      case ExportDoneEvent():
        exportState = ExportState(
          phase: ExportPhase.done,
          progress: 1,
          result: e,
        );
        notifyListeners();
      case ExportCancelledEvent():
        exportState = const ExportState();
        notifyListeners();
      case ExportErrorEvent():
        exportState = ExportState(
          phase: ExportPhase.error,
          errorCode: e.code,
          errorMessage: e.message,
        );
        notifyListeners();
      default:
        break;
    }
  }

  @override
  void dispose() {
    _disposed = true;
    ScreenAwake.set(this, false);
    playhead.dispose();
    // A voice-over still recording must not outlive the screen.
    if (recordingVoice) unawaited(native.stopVoice());
    // Captions still being made for this video stop with it, so they can never land in the next one.
    if (sttBusy) unawaited(native.sttCancel());
    _saveTimer?.cancel();
    _sub.cancel();
    // Fire and forget: the project must survive leaving the screen.
    unawaited(flush());
    super.dispose();
  }
}
