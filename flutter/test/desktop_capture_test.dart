import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart' show RxBool;
import 'package:flutter_hbb/mobile/widgets/desktop_capture.dart';
import 'package:flutter_hbb/models/input_model.dart';
import 'package:flutter_hbb/models/captured_pointer_motion.dart';
import 'package:flutter_hbb/models/model.dart';

class _Input extends Fake implements InputModel {
  @override
  VoidCallback? releaseAndroidCapture;
  @override
  bool get isViewOnly => false;
  @override
  bool get keyboardPerm => true;
  @override
  final relativeMouseMode = RxBool(false);
  int releases = 0;
  @override
  void releaseHeldKeys() {
    releases++;
  }
}

class _Session extends Fake implements FFI {
  @override
  String id = 'peerA';
  @override
  bool closed = false;
  @override
  final _Input inputModel = _Input();
  @override
  final _Model ffiModel = _Model();
}

class _Model extends Fake with ChangeNotifier implements FfiModel {
  @override
  VoidCallback? stopBackgroundAudio;
  @override
  VoidCallback? resumeBackgroundAudio;
  @override
  bool remoteAudioEnabled = true;
}

Future<void> showControls(WidgetTester tester,
    {bool visible = true, bool muted = false}) async {
  final session = tester
      .state<AndroidCaptureSessionState>(find.byType(AndroidCaptureSession));
  await tester.pumpWidget(MaterialApp(
      home: Scaffold(
          body: Stack(children: [
    Focus(
        focusNode: session.widget.remoteFocus, child: const SizedBox.expand()),
    session.widget,
    if (visible)
      Positioned(
          left: 200,
          width: 320,
          top: 0,
          bottom: 0,
          child: SingleChildScrollView(
              child: Column(children: [
            session.inputSettings(),
            session.audioOption(muted: muted),
          ]))),
  ]))));
  await tester.pumpAndSettle();
}

void main() {
  test('fixed speed scales both axes and default matches v2', () {
    final motion = CapturedPointerMotion();
    const raw = Offset(-3.5, 6);
    expect(motion.apply(raw, 1, 1), raw);
    for (final speed in [.25, 1.75, 5.0]) {
      motion.speed = speed;
      expect(motion.apply(raw, 2, 1), raw * speed);
    }
  });

  test('acceleration is bounded and resets between bursts and devices', () {
    final motion = CapturedPointerMotion()
      ..accelerate = true
      ..speed = 2;
    for (var t = 0; t <= 100; t += 10) {
      expect(motion.apply(const Offset(1, 0), t, 1), const Offset(2, 0));
    }
    motion.apply(const Offset(80, 0), 110, 1);
    expect(motion.gain, 4);
    motion.apply(const Offset(1, 0), 111, 2);
    expect(motion.gain, 2);
    motion.apply(const Offset(40, 0), 115, 2);
    motion.apply(const Offset(1, 0), 300, 2);
    expect(motion.gain, 2);
  });

  test('same velocity yields the same gain at different event rates', () {
    double gain(int interval) {
      final motion = CapturedPointerMotion()..accelerate = true;
      for (var t = 0; t <= 160; t += interval) {
        motion.apply(Offset(interval * .5, 0), t, 1);
      }
      return motion.gain;
    }

    expect(gain(8), closeTo(gain(16), .0001));
    expect(gain(8), inExclusiveRange(1, 2));
  });

  testWidgets('speed settings survive session recreation and reset',
      (tester) async {
    final focus = FocusNode();
    const channel = MethodChannel('rustdesk/desktop');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    Map settings = {};
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'pointerSettings') settings = call.arguments as Map;
      return settings;
    });
    Future<void> tap(Finder target) async {
      await tester.ensureVisible(target);
      await tester.pumpAndSettle();
      await tester.tap(target);
      await tester.pumpAndSettle();
    }

    Future<void> show() async {
      await tester.pumpWidget(MaterialApp(
          home: Scaffold(
              body: Stack(children: [
        Focus(focusNode: focus, child: const SizedBox.expand()),
        AndroidCaptureSession(ffi: _Session(), remoteFocus: focus),
      ]))));
      await showControls(tester);
      await tap(find.textContaining('滑鼠靈敏度'));
    }

    await show();
    await tap(find.text('2×'));
    await tap(find.text('動態加速度'));
    expect(settings, {'speed': 2.0, 'accelerate': true});
    await tester.pumpWidget(const SizedBox());
    await show();
    expect(find.textContaining('靈敏度   2.00×'), findsOneWidget);
    expect(
        tester
            .widget<SwitchListTile>(
                find.widgetWithText(SwitchListTile, '動態加速度'))
            .value,
        isTrue);
    await tap(find.text('恢復預設'));
    expect(settings, {'speed': 1.0, 'accelerate': false});
    await tester.pumpWidget(const SizedBox());
    messenger.setMockMethodCallHandler(channel, null);
    focus.dispose();
  });

  testWidgets(
      'background playback survives input release and stops on disconnect',
      (tester) async {
    final session = _Session();
    final focus = FocusNode();
    const channel = MethodChannel('rustdesk/desktop');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final requests = <bool>[];
    var keyboard = false;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'audio' || call.method == 'audioPreference') {
        requests.add(call.arguments as bool);
        return {'running': requests.last, 'notifications': true};
      }
      if (call.method == 'keyboard') keyboard = call.arguments == true;
      return {
        'keyboard': keyboard,
        'api': true,
        'permission': true,
        'focus': true,
        'sdk': 37
      };
    });
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: Stack(children: [
      Focus(focusNode: focus, child: const SizedBox.expand()),
      AndroidCaptureSession(ffi: session, remoteFocus: focus),
    ]))));
    Future<void> tap(Finder target) async {
      await tester.tap(target);
      await tester.pumpAndSettle();
    }

    await showControls(tester);
    expect(requests, isEmpty);
    final toggle = find.text('背景持續播放音訊');
    await showControls(tester, muted: true);
    expect(
        tester
            .widget<CheckboxListTile>(
                find.widgetWithText(CheckboxListTile, '背景持續播放音訊'))
            .onChanged,
        isNull);
    await showControls(tester);
    session.ffiModel.remoteAudioEnabled = false;
    await tap(toggle);
    expect(requests, isEmpty);
    expect(find.textContaining('請先取消靜音'), findsOneWidget);
    session.ffiModel.remoteAudioEnabled = true;
    await tap(toggle);
    expect(find.textContaining('播放服務運行中'), findsOneWidget);
    await tap(find.text('捕獲鍵盤與系統快捷鍵'));
    await showControls(tester, visible: false);
    expect(find.text('解除捕獲'), findsNothing);
    await showControls(tester);
    await tap(find.text('捕獲鍵盤與系統快捷鍵'));
    expect(keyboard, isFalse);
    expect(requests, [true]);
    session.ffiModel.stopBackgroundAudio!();
    await tester.pumpAndSettle();
    expect(requests, [true, false]);
    await showControls(tester);
    await tap(toggle);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
    expect(requests, [true, false, true, false]);
    expect(session.ffiModel.stopBackgroundAudio, isNull);
    messenger.setMockMethodCallHandler(channel, null);
    focus.dispose();
  });

  testWidgets('mouse and keyboard are independent and release on focus loss',
      (tester) async {
    final session = _Session();
    final node = FocusNode();
    final calls = <String>[];
    const channel = MethodChannel('rustdesk/desktop');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    var keyboard = false;
    var mouse = false;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      if (call.method == 'keyboard') keyboard = call.arguments == true;
      if (call.method == 'mouse') mouse = call.arguments == true;
      if (call.method == 'release') mouse = keyboard = false;
      return {
        'mouse': mouse,
        'keyboard': keyboard,
        'api': true,
        'permission': true,
        'focus': true,
        'sdk': 37
      };
    });
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: Stack(children: [
      Focus(focusNode: node, child: const SizedBox.expand()),
      AndroidCaptureSession(ffi: session, remoteFocus: node),
    ]))));
    expect(calls, ['state']);
    await showControls(tester);
    expect(find.text('鍵鼠診斷'), findsNothing);
    Future<void> toggle(String title) async {
      await tester.tap(find.text(title));
      await tester.pumpAndSettle();
    }

    const mouseTitle = '捕獲滑鼠';
    const keyboardTitle = '捕獲鍵盤與系統快捷鍵';
    await toggle(keyboardTitle);
    await toggle(mouseTitle);
    expect([mouse, keyboard], [true, true]);
    await showControls(tester, visible: false);
    expect(find.text('解除捕獲'), findsNothing);
    expect([mouse, keyboard], [true, true]);
    await showControls(tester);
    await toggle(mouseTitle);
    expect([mouse, keyboard], [false, true]);
    await toggle(mouseTitle);
    await toggle(keyboardTitle);
    expect([mouse, keyboard], [true, false]);
    await toggle(keyboardTitle);
    node.unfocus();
    await tester.pumpAndSettle();
    expect([mouse, keyboard], [false, false]);
    expect(session.inputModel.releases, 2);
    node.requestFocus();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect([mouse, keyboard], [true, true]);
    expect(calls, isNot(contains('panel')));
    await tester.pumpWidget(const SizedBox());
    messenger.setMockMethodCallHandler(channel, null);
    node.dispose();
  });

  testWidgets(
      'system UI suspends capture, global preferences and manual opt-out',
      (tester) async {
    const channel = MethodChannel('rustdesk/desktop');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final prefs = <String, bool>{};
    final node = FocusNode();
    var mouse = false, keyboard = false, focused = true;
    Map<String, dynamic> snapshot() => {
          'mouse': mouse,
          'keyboard': keyboard,
          'focus': focused,
          'api': true,
          'permission': true,
          'sdk': 37,
        };
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'captureSettings') {
        final args = call.arguments as Map;
        prefs['captureMouse'] = args['mouse'] as bool;
        prefs['captureKeyboard'] = args['keyboard'] as bool;
        return null;
      }
      if (call.method == 'state') return {...snapshot(), ...prefs};
      if (call.method == 'keyboard') keyboard = call.arguments == true;
      if (call.method == 'mouse') mouse = call.arguments == true;
      if (call.method == 'release') mouse = keyboard = false;
      return snapshot();
    });
    Future<void> connect(String id) async {
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(MaterialApp(
          home: Scaffold(
              body: Stack(children: [
        Focus(focusNode: node, child: const SizedBox.expand()),
        AndroidCaptureSession(ffi: _Session()..id = id, remoteFocus: node),
      ]))));
      node.requestFocus();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
    }

    await connect('peerA');
    await showControls(tester);
    final session = tester
        .state<AndroidCaptureSessionState>(find.byType(AndroidCaptureSession));
    Future<void> window(bool active) async {
      focused = active;
      if (!active) {
        mouse = keyboard = false;
        await session.event(MethodCall('released', snapshot()));
      }
      await session.event(MethodCall('windowFocus', snapshot()));
      await tester.pump(const Duration(milliseconds: 300));
    }

    for (final label in ['捕獲滑鼠', '捕獲鍵盤與系統快捷鍵']) {
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
    }
    expect(prefs, {'captureMouse': true, 'captureKeyboard': true});
    await window(false);
    expect([mouse, keyboard], [false, false]);
    await window(true);
    expect([mouse, keyboard], [true, true]);
    await tester.tap(find.text('捕獲滑鼠'));
    await tester.pumpAndSettle();
    await window(false);
    await window(true);
    expect([mouse, keyboard], [false, true]);
    await window(false);
    session.input.releaseAndroidCapture!();
    await window(true);
    expect([mouse, keyboard], [false, false]);
    await connect('peerB');
    expect([mouse, keyboard], [false, true]);
    await connect('peerA');
    expect([mouse, keyboard], [false, true]);
    await tester.pumpWidget(const SizedBox());
    messenger.setMockMethodCallHandler(channel, null);
    node.dispose();
  });

  testWidgets(
      'background audio preference survives mute and reconnect across peers',
      (tester) async {
    const channel = MethodChannel('rustdesk/desktop');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    var enabled = false, running = false;
    Map<String, bool> audio() =>
        {'enabled': enabled, 'running': running, 'notifications': true};
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'state') return {'focus': true, 'audio': audio()};
      if (call.method == 'audioPreference') enabled = call.arguments == true;
      if (call.method == 'audio' || call.method == 'audioPreference') {
        running = call.arguments == true;
        return audio();
      }
      return null;
    });
    final focus = FocusNode();
    Future<_Session> connect(String id, bool muted) async {
      await tester.pumpWidget(const SizedBox());
      final session = _Session()..id = id;
      session.ffiModel.remoteAudioEnabled = !muted;
      await tester.pumpWidget(MaterialApp(
          home: Scaffold(
              body: Stack(children: [
        Focus(focusNode: focus, child: const SizedBox.expand()),
        AndroidCaptureSession(ffi: session, remoteFocus: focus),
      ]))));
      await showControls(tester, muted: muted);
      return session;
    }

    await connect('A', false);
    expect(running, isFalse);
    final toggle = find.text('背景持續播放音訊');
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect([enabled, running], [true, true]);
    final muted = await connect('B', true);
    expect([enabled, running], [true, false]);
    muted.ffiModel.remoteAudioEnabled = true;
    muted.ffiModel.resumeBackgroundAudio!();
    await tester.pumpAndSettle();
    expect(running, isTrue);
    await connect('C', false);
    expect(running, isTrue);
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    await connect('A', false);
    expect([enabled, running], [false, false]);
    await tester.pumpWidget(const SizedBox());
    messenger.setMockMethodCallHandler(channel, null);
    focus.dispose();
  });
}
