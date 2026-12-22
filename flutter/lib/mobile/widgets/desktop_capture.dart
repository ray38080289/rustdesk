import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../models/input_model.dart';
import '../../models/captured_pointer_motion.dart';
import '../../models/model.dart';

class AndroidCaptureSession extends StatefulWidget {
  final FFI ffi;
  final FocusNode remoteFocus;
  const AndroidCaptureSession(
      {super.key, required this.ffi, required this.remoteFocus});

  @override
  State<AndroidCaptureSession> createState() => AndroidCaptureSessionState();
}

class AndroidCaptureSessionState extends State<AndroidCaptureSession> {
  // The toolbar sheets are separate subtrees. Closing either must not end capture.
  final _revision = ValueNotifier<int>(0);
  void change(VoidCallback update) {
    if (!mounted) return;
    update();
    _revision.value++;
  }

  static const channel = MethodChannel('rustdesk/desktop');
  static const buttons = {
    1: MouseButtons.left,
    2: MouseButtons.right,
    4: MouseButtons.wheel
  };
  late final InputModel input = widget.ffi.inputModel;
  Map state = {};
  Map audio = {};
  bool audioRequested = false;
  bool audioDeferred = false;
  bool get playing => audio['running'] == true;

  // Keep preferences separate from Android's temporary capture ownership.
  late final String peer = widget.ffi.id;
  bool wantMouse = false;
  bool wantKeyboard = false;
  bool stopped = false;
  Timer? restoreTimer;
  bool mouse = false;
  bool keyboard = false;
  int pressed = 0;
  double vx = 0, vy = 0;

  final motion = CapturedPointerMotion();
  bool loaded = false;

  String saveError = '';

  @override
  void initState() {
    super.initState();
    channel.setMethodCallHandler(event);
    unawaited(loadState());
    input.releaseAndroidCapture = release;
    widget.ffi.ffiModel.stopBackgroundAudio = stopAudio;
    widget.ffi.ffiModel.resumeBackgroundAudio = resumeAudio;
    widget.ffi.ffiModel.addListener(checkPermission);
    widget.remoteFocus.addListener(checkFocus);
  }

  Future<void> loadState() async {
    final result = await channel.invokeMapMethod('state');
    if (!mounted || result == null) return;
    if (!stopped) {
      wantMouse = result['captureMouse'] == true;
      wantKeyboard = result['captureKeyboard'] == true;
    }
    update(result);
    if (!stopped) resumeAudio();
    scheduleRestore();
  }

  void scheduleRestore() {
    restoreTimer?.cancel();
    if ((!wantMouse && !wantKeyboard) || stopped) return;
    // Android may still be moving focus from the notification shade.
    restoreTimer = Timer(const Duration(milliseconds: 200), () async {
      if (!canRestore) return;
      if (wantKeyboard &&
          !keyboard &&
          state['api'] == true &&
          state['permission'] == true) {
        await command('keyboard', true);
      }
      if (canRestore && wantMouse && !mouse && (state['sdk'] ?? 0) >= 26) {
        await command('mouse', true);
      }
    });
  }

  bool get canRestore =>
      mounted &&
      !stopped &&
      state['focus'] == true &&
      widget.remoteFocus.hasFocus &&
      input.keyboardPerm &&
      !input.isViewOnly &&
      !widget.ffi.closed &&
      widget.ffi.id == peer;

  void checkFocus() {
    if (widget.remoteFocus.hasFocus) {
      scheduleRestore();
    } else {
      suspend();
    }
  }

  Future<void> select(String name, bool enabled) async {
    if (enabled && (!input.keyboardPerm || input.isViewOnly)) return;
    stopped = false;
    change(() {
      if (name == 'mouse') {
        wantMouse = enabled;
      } else {
        wantKeyboard = enabled;
      }
    });
    unawaited(channel.invokeMethod<void>(
        'captureSettings', {'mouse': wantMouse, 'keyboard': wantKeyboard}));
    await command(name, enabled);
  }

  void checkPermission() {
    if (!input.keyboardPerm || input.isViewOnly) release();
  }

  void resumeAudio() {
    if (!mounted ||
        audio['enabled'] != true ||
        audioRequested ||
        widget.ffi.closed ||
        widget.ffi.id != peer ||
        !widget.ffi.ffiModel.remoteAudioEnabled) return;
    audioDeferred = state['focus'] != true;
    if (!audioDeferred) unawaited(setAudio(true));
  }

  void stopAudio() {
    audioDeferred = false;
    if (!audioRequested && !playing && audio['pending'] != true) return;
    unawaited(setAudio(false));
  }

  void updateAudio(Map value) {
    if (!mounted) return;
    change(() {
      audio = value;
      audioRequested = playing || audio['pending'] == true;
    });
  }

  Future<void> setAudio(bool enabled, {bool remember = false}) async {
    audioDeferred = false;
    if (enabled && !widget.ffi.ffiModel.remoteAudioEnabled) {
      updateAudio({'error': '請先取消靜音並確認遠端允許音訊'});
      return;
    }
    audioRequested = enabled;
    try {
      final result = await channel.invokeMapMethod(
          remember ? 'audioPreference' : 'audio', enabled);
      if (result != null) updateAudio(result);
    } on PlatformException catch (e) {
      updateAudio({'error': '無法變更背景音訊（${e.code}）'});
    }
  }

  void clearButtons() {
    motion.reset();
    buttons.forEach((bit, button) {
      if ((pressed & bit) != 0) input.releaseCapturedButton(button);
    });
    pressed = 0;
    vx = vy = 0;
  }

  void release() {
    stopped = true;
    if (wantMouse || wantKeyboard) {
      wantMouse = wantKeyboard = false;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _revision.value++;
      });
    }
    suspend();
  }

  void suspend() {
    restoreTimer?.cancel();
    if (!mouse && !keyboard && pressed == 0) return;
    clearButtons();
    input.releaseHeldKeys();
    mouse = keyboard = false;
    channel.invokeMethod('release');
  }

  void update(Map value) {
    if (!mounted) return;
    if (value['audio'] is Map) updateAudio(value['audio']);
    change(() {
      state = value;
      if (!loaded) {
        motion.speed = (value['speed'] as num? ?? 1).toDouble().clamp(.25, 5.0);
        motion.accelerate = value['accelerate'] == true;
        loaded = true;
      }
      mouse = state['mouse'] == true || state['pending'] == true;
      keyboard = state['keyboard'] == true;
    });
  }

  Future<void> command(String name, bool enabled) async {
    if (enabled) {
      if (!input.keyboardPerm || input.isViewOnly) return;
      widget.remoteFocus.requestFocus();
      if (name == 'mouse') {
        if (input.relativeMouseMode.value) input.setRelativeMouseMode(false);
        mouse = true;
      } else {
        keyboard = true;
      }
    } else if (name == 'mouse') {
      clearButtons();
      mouse = false;
    } else {
      input.releaseHeldKeys();
      keyboard = false;
    }
    final result = await channel.invokeMapMethod(name, enabled);
    if (result != null) update(result);
  }

  Future<void> event(MethodCall call) async {
    if (!mounted) return;
    if (call.method == 'audioState') {
      updateAudio(call.arguments as Map);
    } else if (call.method == 'windowFocus') {
      update(call.arguments as Map);
      if (state['focus'] == true) {
        if (audioDeferred) resumeAudio();
        scheduleRestore();
      } else {
        suspend();
      }
    } else if (call.method == 'released' || call.method == 'state') {
      if (call.method == 'released' && (mouse || keyboard)) {
        clearButtons();
        input.releaseHeldKeys();
      }
      update(call.arguments as Map);
    } else if (call.method == 'pointer' && mouse) {
      if (!input.keyboardPerm || input.isViewOnly) {
        release();
        return;
      }
      if (!widget.remoteFocus.hasFocus) {
        suspend();
        return;
      }
      final a = (call.arguments as List).cast<num>();
      final delta = Offset(a[0].toDouble(), a[1].toDouble());
      if (delta != Offset.zero) {
        final scaled = motion.apply(delta, a[5].toInt(), a[6].toInt());
        final cursor = widget.ffi.cursorModel;

        cursor.updatePan(scaled / MediaQuery.devicePixelRatioOf(context),
            Offset.zero, false);
      }
      final next = a[2].toInt();
      buttons.forEach((bit, button) {
        if (((pressed ^ next) & bit) != 0) {
          input.sendMouse((next & bit) != 0 ? 'down' : 'up', button);
        }
      });
      pressed = next;
      vx -= a[4];
      vy += a[3];
      if (vx.abs() >= 1 || vy.abs() >= 1) {
        input.capturedWheel(vx.truncate(), vy.truncate());
        vx -= vx.truncate();
        vy -= vy.truncate();
      }
    }
  }

  @override
  void dispose() {
    widget.remoteFocus.removeListener(checkFocus);
    widget.ffi.ffiModel.removeListener(checkPermission);
    widget.ffi.ffiModel.stopBackgroundAudio = null;
    widget.ffi.ffiModel.resumeBackgroundAudio = null;
    stopAudio();
    input.releaseAndroidCapture = null;
    release();

    channel.setMethodCallHandler(null);
    _revision.dispose();
    super.dispose();
  }

  Future<void> saveMotion() async {
    try {
      await channel.invokeMethod('pointerSettings',
          {'speed': motion.speed, 'accelerate': motion.accelerate});
      if (mounted && saveError.isNotEmpty) change(() => saveError = '');
    } on PlatformException {
      if (mounted) change(() => saveError = '設定未儲存，僅本次生效');
    }
  }

  void tune(double speed, bool accelerate, {bool save = true}) {
    change(() {
      motion.speed = speed;
      motion.accelerate = accelerate;
      motion.reset();
    });
    if (save) unawaited(saveMotion());
  }

  Widget motionControls() {
    final label = '${motion.speed.toStringAsFixed(2)}×';
    return ExpansionTile(
      tilePadding: EdgeInsets.zero,
      title: Text('滑鼠靈敏度   $label', style: const TextStyle(fontSize: 14)),
      children: [
        Slider(
          min: .25,
          max: 5,
          divisions: 19,
          value: motion.speed,
          label: label,
          onChanged: (v) => tune(v, motion.accelerate, save: false),
          onChangeEnd: (_) => saveMotion(),
        ),
        Wrap(spacing: 4, children: [
          for (final value in [1, 2, 3, 4])
            OutlinedButton(
                style:
                    OutlinedButton.styleFrom(minimumSize: const Size(48, 36)),
                onPressed: () => tune(value.toDouble(), motion.accelerate),
                child: Text('$value×')),
        ]),
        SwitchListTile(
          dense: true,
          contentPadding: EdgeInsets.zero,
          title: const Text('動態加速度'),
          subtitle: Text('快移時最高 ${(motion.speed * 2).toStringAsFixed(2)}×'),
          value: motion.accelerate,
          onChanged: (v) => tune(motion.speed, v),
        ),
        Row(children: [
          const Expanded(child: Text('捕獲時生效 · 自動儲存')),
          TextButton(
              onPressed: () => tune(1, false), child: const Text('恢復預設')),
        ]),
        if (saveError.isNotEmpty) Text(saveError),
      ],
    );
  }

  Widget inputSettings() => ValueListenableBuilder<int>(
      valueListenable: _revision,
      builder: (context, _, __) {
        final allowed =
            input.keyboardPerm && !input.isViewOnly && state['focus'] == true;
        final api = state['api'] == true;
        final granted = state['permission'] == true;
        return ExcludeFocus(
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
              CheckboxListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  controlAffinity: ListTileControlAffinity.leading,
                  title: const Text('捕獲滑鼠'),
                  value: wantMouse,
                  onChanged: wantMouse || (allowed && (state['sdk'] ?? 0) >= 26)
                      ? (v) => select('mouse', v == true)
                      : null),
              CheckboxListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  controlAffinity: ListTileControlAffinity.leading,
                  title: const Text('捕獲鍵盤與系統快捷鍵'),
                  value: wantKeyboard,
                  onChanged: wantKeyboard || (allowed && api && granted)
                      ? (v) => select('keyboard', v == true)
                      : null),
              if (!input.keyboardPerm || input.isViewOnly)
                const Text('目前沒有遠端控制權限'),
              if ((state['notice'] ?? '') != '') Text(state['notice']),
              motionControls(),
            ]));
      });

  Widget audioOption({required bool muted}) => ValueListenableBuilder<int>(
      valueListenable: _revision,
      builder: (context, _, __) {
        final pending = audio['pending'] == true;
        final error = audio['error'] ?? '';
        return CheckboxListTile(
          contentPadding: EdgeInsets.zero,
          visualDensity: VisualDensity.compact,
          title: const Text('背景持續播放音訊'),
          subtitle: Text(muted
              ? '請先取消靜音'
              : error != ''
                  ? error
                  : pending
                      ? '正在啟動播放服務…'
                      : playing
                          ? (audio['notifications'] == false
                              ? '播放服務運行中 · 通知已停用'
                              : '播放服務運行中 · 斷線後停止')
                          : '所有連線共用 · 最小化後繼續播放'),
          value: audio['enabled'] == true || playing || pending,
          onChanged: muted ? null : (v) => setAudio(v == true, remember: true),
        );
      });

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}
