import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../models/input_model.dart';
import '../../models/model.dart';

class DesktopCapturePanel extends StatefulWidget {
  final FFI ffi;
  final FocusNode remoteFocus;
  const DesktopCapturePanel(
      {super.key, required this.ffi, required this.remoteFocus});

  @override
  State<DesktopCapturePanel> createState() => _DesktopCapturePanelState();
}

class _DesktopCapturePanelState extends State<DesktopCapturePanel> {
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
  bool get playing => audio['running'] == true;
  bool open = false;
  bool mouse = false;
  bool keyboard = false;
  int pressed = 0;
  double vx = 0, vy = 0;
  String key = '—', movement = '—';
  Timer? refresh;

  @override
  void initState() {
    super.initState();
    channel.setMethodCallHandler(event);
    input.releaseAndroidCapture = release;
    widget.ffi.ffiModel.stopBackgroundAudio = stopAudio;
    widget.ffi.ffiModel.addListener(checkPermission);
    widget.remoteFocus.addListener(checkFocus);
  }

  void checkFocus() {
    if (!widget.remoteFocus.hasFocus && (keyboard || mouse)) release();
  }

  void checkPermission() {
    if (!input.keyboardPerm || input.isViewOnly) release();
  }

  void stopAudio() {
    if (!audioRequested && !playing && audio['pending'] != true) return;
    unawaited(setAudio(false));
  }

  void updateAudio(Map value) {
    if (!mounted) return;
    setState(() {
      audio = value;
      audioRequested = playing || audio['pending'] == true;
    });
  }

  Future<void> setAudio(bool enabled) async {
    if (enabled && !widget.ffi.ffiModel.remoteAudioEnabled) {
      updateAudio({'error': '請先取消靜音並確認遠端允許音訊'});
      return;
    }
    audioRequested = enabled;
    try {
      final result = await channel.invokeMapMethod('audio', enabled);
      if (result != null) updateAudio(result);
    } on PlatformException catch (e) {
      updateAudio({'error': '無法變更背景音訊（${e.code}）'});
    }
  }

  void clearButtons() {
    buttons.forEach((bit, button) {
      if ((pressed & bit) != 0) input.releaseCapturedButton(button);
    });
    pressed = 0;
    vx = vy = 0;
  }

  void release() {
    if (!mouse && !keyboard && pressed == 0) return;
    clearButtons();
    input.releaseHeldKeys();
    mouse = keyboard = false;
    channel.invokeMethod('release');
  }

  void update(Map value) {
    if (!mounted) return;
    if (value['audio'] is Map) updateAudio(value['audio']);
    setState(() {
      state = value;
      mouse = state['mouse'] == true || state['pending'] == true;
      keyboard = state['keyboard'] == true;
    });
  }

  Future<void> command(String name, bool enabled) async {
    if (name == 'panel') {
      setState(() {
        open = enabled;
        key = movement = '—';
      });
    } else if (enabled) {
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
    } else if (call.method == 'released' || call.method == 'state') {
      if (call.method == 'released' && (mouse || keyboard)) {
        clearButtons();
        input.releaseHeldKeys();
      }
      update(call.arguments as Map);
    } else if (call.method == 'key' && open) {
      setState(() => key = call.arguments as String);
    } else if (call.method == 'pointer' && mouse) {
      if (!input.keyboardPerm ||
          input.isViewOnly ||
          !widget.remoteFocus.hasFocus) {
        release();
        return;
      }
      final a = (call.arguments as List).cast<num>();
      final delta = Offset(a[0].toDouble(), a[1].toDouble());
      if (delta != Offset.zero) {
        widget.ffi.cursorModel.updatePan(
            delta / MediaQuery.devicePixelRatioOf(context), Offset.zero, false);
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
      if (open) {
        movement = 'Δ ${a[0]}, ${a[1]}   按鍵 $pressed   滾輪 ${a[3]}';
        refresh ??= Timer(const Duration(milliseconds: 100), () {
          refresh = null;
          if (mounted) setState(() {});
        });
      }
    }
  }

  @override
  void dispose() {
    refresh?.cancel();
    widget.remoteFocus.removeListener(checkFocus);
    widget.ffi.ffiModel.removeListener(checkPermission);
    widget.ffi.ffiModel.stopBackgroundAudio = null;
    stopAudio();
    input.releaseAndroidCapture = null;
    release();
    channel.invokeMethod('panel', false);
    channel.setMethodCallHandler(null);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final active = mouse || keyboard;
    final size = MediaQuery.sizeOf(context);
    final allowed =
        input.keyboardPerm && !input.isViewOnly && state['focus'] == true;
    final api = state['api'] == true;
    final granted = state['permission'] == true;
    return ExcludeFocus(
        child: Material(
      elevation: 5,
      color: const Color(0xf51b2433),
      borderRadius: BorderRadius.circular(14),
      child: Theme(
          data: ThemeData.dark(useMaterial3: true),
          child: DefaultTextStyle(
              style: const TextStyle(
                  color: Colors.white, fontSize: 13, height: 1.5),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Row(mainAxisSize: MainAxisSize.min, children: [
                  if (active)
                    TextButton.icon(
                        onPressed: release,
                        icon: const Icon(Icons.lock_open, size: 16),
                        label: const Text('解除捕獲',
                            style: TextStyle(color: Colors.orangeAccent))),
                  if (open) const Text('桌面模式'),
                  IconButton(
                      tooltip: open ? '收合' : '桌面模式與診斷',
                      onPressed: () => command('panel', !open),
                      icon: Icon(open
                          ? Icons.expand_less
                          : Icons.desktop_windows_outlined)),
                ]),
                if (open)
                  SizedBox(
                      width: (size.width - 32).clamp(160, 312).toDouble(),
                      child: ConstrainedBox(
                        constraints:
                            BoxConstraints(maxHeight: size.height * .6),
                        child: SingleChildScrollView(
                            padding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
                            child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  SwitchListTile(
                                      contentPadding: EdgeInsets.zero,
                                      dense: true,
                                      title: const Text('捕獲滑鼠'),
                                      value: mouse,
                                      onChanged: mouse ||
                                              (allowed &&
                                                  (state['sdk'] ?? 0) >= 26)
                                          ? (v) => command('mouse', v)
                                          : null),
                                  SwitchListTile(
                                      contentPadding: EdgeInsets.zero,
                                      dense: true,
                                      title: const Text('捕獲鍵盤與系統快捷鍵'),
                                      value: keyboard,
                                      onChanged: keyboard ||
                                              (allowed && api && granted)
                                          ? (v) => command('keyboard', v)
                                          : null),
                                  const Text('長按 Esc 兩秒，或觸控「解除捕獲」。',
                                      style: TextStyle(
                                          color: Colors.orangeAccent)),
                                  const Divider(),
                                  SwitchListTile(
                                    contentPadding: EdgeInsets.zero,
                                    dense: true,
                                    title: const Text('背景持續播放音訊'),
                                    subtitle: Text(playing
                                        ? '播放服務運行中 · 斷線後停止'
                                        : audio['pending'] == true
                                            ? '正在啟動播放服務…'
                                            : '僅限本次連線 · 最小化後繼續播放'),
                                    value: playing || audio['pending'] == true,
                                    onChanged: setAudio,
                                  ),
                                  if ((audio['error'] ?? '') != '')
                                    Text(audio['error'],
                                        style: const TextStyle(
                                            color: Colors.orangeAccent)),
                                  if (playing &&
                                      audio['notifications'] == false)
                                    const Text('系統通知未開啟，可在此關閉背景播放。'),
                                  const Divider(),
                                  Text(
                                      'Android API ${state["sdk"] ?? "…"}   ·   視窗${state["focus"] == true ? "已聚焦" : "未聚焦"}'),
                                  Text(
                                      '鍵盤 API ${api ? "可用" : "未偵測"}   ·   權限${granted ? "已授予" : "未授予"}'),
                                  Text(
                                      '鍵盤請求 ${keyboard ? "已開啟" : "關閉"}   ·   滑鼠 ${state["pending"] == true ? "等待中" : mouse ? "已捕獲" : "關閉"}'),
                                  if (!input.keyboardPerm || input.isViewOnly)
                                    const Text('目前沒有遠端控制權限'),
                                  if ((state['notice'] ?? '') != '')
                                    Text(state['notice']),
                                  const Divider(),
                                  const Text('Android 收到的快捷鍵',
                                      style: TextStyle(
                                          color: Colors.lightBlueAccent)),
                                  Text(key),
                                  Text(movement),
                                ])),
                      )),
              ]))),
    ));
  }
}
