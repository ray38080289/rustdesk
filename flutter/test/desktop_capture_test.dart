import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_hbb/mobile/widgets/desktop_capture.dart';
import 'package:flutter_hbb/models/input_model.dart';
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

void main() {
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

    await tap(find.byIcon(Icons.desktop_windows_outlined));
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
    await tap(find.byIcon(Icons.desktop_windows_outlined));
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
    await tester.tap(find.byIcon(Icons.desktop_windows_outlined));
    await tester.pumpAndSettle();
    expect(find.textContaining('API 37'), findsOneWidget);
    await tester.tap(find.text('捕獲鍵盤與系統快捷鍵'));
    await tester.pumpAndSettle();
    expect(keyboard, isTrue);
    await tester.tap(find.byIcon(Icons.expand_less));
    await tester.pumpAndSettle();
    await tester.tap(find.text('解除捕獲'));
    await tester.pumpAndSettle();
    expect(keyboard, isFalse);
    expect(session.inputModel.releases, 1);
    await tester.pumpWidget(const SizedBox());
    messenger.setMockMethodCallHandler(channel, null);
    node.dispose();
  });
}
