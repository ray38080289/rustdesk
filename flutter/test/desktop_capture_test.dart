import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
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
  int releases = 0;
  @override
  void releaseHeldKeys() {
    releases++;
  }
}

class _Session extends Fake implements FFI {
  @override
  final _Input inputModel = _Input();
  @override
  final _Model ffiModel = _Model();
}

class _Model extends Fake with ChangeNotifier implements FfiModel {
  @override
  VoidCallback? stopBackgroundAudio;
  @override
  bool remoteAudioEnabled = true;
}

Future<void> openDesktopPanel(WidgetTester tester) async {
  tester
      .state<DesktopCapturePanelState>(find.byType(DesktopCapturePanel))
      .showPanel();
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

  testWidgets('speed settings survive panel recreation and reset',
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
        DesktopCapturePanel(ffi: _Session(), remoteFocus: focus),
      ]))));
      await openDesktopPanel(tester);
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
      if (call.method == 'audio') {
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
      DesktopCapturePanel(ffi: session, remoteFocus: focus),
    ]))));
    Future<void> tap(Finder target) async {
      await tester.tap(target);
      await tester.pumpAndSettle();
    }

    await openDesktopPanel(tester);
    expect(requests, isEmpty);
    final toggle = find.text('背景持續播放音訊');
    session.ffiModel.remoteAudioEnabled = false;
    await tap(toggle);
    expect(requests, isEmpty);
    expect(find.textContaining('請先取消靜音'), findsOneWidget);
    session.ffiModel.remoteAudioEnabled = true;
    await tap(toggle);
    expect(find.textContaining('播放服務運行中'), findsOneWidget);
    await tap(find.text('捕獲鍵盤與系統快捷鍵'));
    await tap(find.byIcon(Icons.expand_less));
    await tap(find.text('解除捕獲'));
    expect(requests, [true]);
    session.ffiModel.stopBackgroundAudio!();
    await tester.pumpAndSettle();
    expect(requests, [true, false]);
    await openDesktopPanel(tester);
    await tap(toggle);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
    expect(requests, [true, false, true, false]);
    expect(session.ffiModel.stopBackgroundAudio, isNull);
    messenger.setMockMethodCallHandler(channel, null);
    focus.dispose();
  });

  testWidgets('capture is opt-in and can be released with panel collapsed',
      (tester) async {
    final session = _Session();
    final node = FocusNode();
    final calls = <String>[];
    const channel = MethodChannel('rustdesk/desktop');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    var keyboard = false;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      if (call.method == 'keyboard') keyboard = call.arguments == true;
      if (call.method == 'release') keyboard = false;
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
      Focus(focusNode: node, child: const SizedBox.expand()),
      DesktopCapturePanel(ffi: session, remoteFocus: node),
    ]))));
    expect(calls, isEmpty);
    expect(find.byIcon(Icons.desktop_windows_outlined), findsNothing);
    await openDesktopPanel(tester);
    expect(find.textContaining('API 37'), findsOneWidget);
    await tester.tap(find.text('捕獲鍵盤與系統快捷鍵'));
    await tester.pumpAndSettle();
    expect(keyboard, isTrue);
    await tester.tap(find.text('捕獲鍵盤與系統快捷鍵'));
    await tester.pumpAndSettle();
    expect(keyboard, isFalse);
    expect(find.text('解除捕獲'), findsNothing);
    await tester.tap(find.text('捕獲鍵盤與系統快捷鍵'));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.expand_less));
    await tester.pumpAndSettle();
    await tester.tap(find.text('解除捕獲'));
    await tester.pumpAndSettle();
    expect(keyboard, isFalse);
    expect(session.inputModel.releases, 2);
    await tester.pumpWidget(const SizedBox());
    messenger.setMockMethodCallHandler(channel, null);
    node.dispose();
  });
}
