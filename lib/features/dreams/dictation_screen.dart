import 'dart:async';
import 'dart:io';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';
import 'package:uuid/uuid.dart';

import '../../core/design.dart';
import '../../core/internal_page.dart';
import '../../data/auth_state.dart';
import '../../data/processing.dart';
import '../../data/providers.dart';
import '../../models/dream.dart';

/// Night-safe voice dictation screen.
/// Records compact AAC-LC `.m4a` (16 kHz mono, 24 kbps ~ 180 KB/min for weak
/// mobile connections), persists locally first so nothing is lost offline, and
/// hands off to the server AI pipeline (transcribe -> analyze -> characters -> cover).
class DictationScreen extends ConsumerStatefulWidget {
  const DictationScreen({super.key});
  @override
  ConsumerState<DictationScreen> createState() => _DictationScreenState();
}

enum _DictationPhase { idle, recording, paused, sending }

class _DictationScreenState extends ConsumerState<DictationScreen>
    with WidgetsBindingObserver {
  final AudioRecorder _recorder = AudioRecorder();
  _DictationPhase phase = _DictationPhase.idle;
  Duration elapsed = Duration.zero;
  double level = 0.0;
  String? _activeDreamId;
  String? _activePath;
  Timer? _tickTimer;
  StreamSubscription<Amplitude>? _ampSub;
  static const _maxDuration = Duration(minutes: 10);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _tickTimer?.cancel();
    _ampSub?.cancel();
    unawaited(_recorder.dispose());
    super.dispose();
  }

  Future<String> _prepareAudioPath(String dreamId) async {
    final base = await getApplicationDocumentsDirectory();
    final dir = Directory(p.join(base.path, 'pending_audio'));
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return p.join(dir.path, '$dreamId.m4a');
  }

  Future<void> _startRecording() async {
    final en = ref.read(englishProvider);
    final auth = ref.read(authProvider);
    final processing = ref.read(processingServiceProvider);

    if (!processing.enabled) {
      await dreamNotice(
        context,
        tr(en, 'Обработка на сервере выключена', 'Server processing is off'),
        tr(
          en,
          'Включи «Обработку на сервере» в настройках, чтобы расшифровывать голосовые записи через ИИ.',
          'Enable Server processing in Settings to transcribe voice dreams with AI.',
        ),
      );
      return;
    }

    if (!auth.isAuthenticated) {
      await dreamNotice(
        context,
        tr(en, 'Нужен аккаунт', 'Sign in required'),
        tr(
          en,
          'Войди в аккаунт в настройках или профиле, чтобы диктовать сны и расшифровывать их с ИИ.',
          'Sign in from Profile or Settings to transcribe voice dreams with AI.',
        ),
      );
      return;
    }

    final permitted = await _recorder.hasPermission();
    if (!mounted) return;
    if (!permitted) {
      await dreamNotice(
        context,
        tr(en, 'Нет доступа к микрофону', 'Microphone access needed'),
        tr(
          en,
          'Разреши доступ к микрофону для DreamSpace в настройках iPhone.',
          'Allow microphone access for DreamSpace in iPhone Settings.',
        ),
      );
      return;
    }

    if (ref.read(settingsProvider)['haptics'] != 'false') {
      HapticFeedback.mediumImpact();
    }

    final dreamId = const Uuid().v4();
    final filePath = await _prepareAudioPath(dreamId);

    try {
      await _recorder.start(
        const RecordConfig(
          encoder: AudioEncoder.aacLc,
          sampleRate: 16000,
          bitRate: 24000,
          numChannels: 1,
        ),
        path: filePath,
      );
    } catch (_) {
      if (!mounted) return;
      await dreamNotice(
        context,
        tr(en, 'Не удалось начать запись', 'Could not start recording'),
        tr(
          en,
          'Проверь, не занят ли микрофон другим приложением.',
          'Check if another app is using the microphone.',
        ),
      );
      return;
    }

    _activeDreamId = dreamId;
    _activePath = filePath;
    elapsed = Duration.zero;
    level = 0.0;

    _tickTimer?.cancel();
    _tickTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted || phase != _DictationPhase.recording) return;
      setState(() => elapsed += const Duration(seconds: 1));
      if (elapsed >= _maxDuration) {
        unawaited(_finishAndSend());
      }
    });

    _ampSub?.cancel();
    _ampSub = _recorder
        .onAmplitudeChanged(const Duration(milliseconds: 140))
        .listen((amp) {
          if (!mounted || phase != _DictationPhase.recording) return;
          // Normalize dBFS (-55..0) -> 0..1 for subtle night-safe halo pulse.
          final norm = ((amp.current + 55) / 55).clamp(0.0, 1.0);
          setState(() => level = norm);
        });

    if (mounted) {
      setState(() => phase = _DictationPhase.recording);
    }
  }

  Future<void> _togglePause() async {
    if (phase == _DictationPhase.recording) {
      await _recorder.pause();
      if (mounted) setState(() => phase = _DictationPhase.paused);
    } else if (phase == _DictationPhase.paused) {
      await _recorder.resume();
      if (mounted) setState(() => phase = _DictationPhase.recording);
    }
  }

  Future<void> _cancelRecording() async {
    _tickTimer?.cancel();
    _ampSub?.cancel();
    try {
      await _recorder.stop();
    } catch (_) {}
    final pth = _activePath;
    if (pth != null) {
      try {
        final f = File(pth);
        if (await f.exists()) await f.delete();
      } catch (_) {}
    }
    _activeDreamId = null;
    _activePath = null;
    if (mounted) {
      setState(() {
        phase = _DictationPhase.idle;
        elapsed = Duration.zero;
        level = 0.0;
      });
    }
  }

  Future<void> _finishAndSend() async {
    final en = ref.read(englishProvider);
    if (ref.read(settingsProvider)['haptics'] != 'false') {
      HapticFeedback.lightImpact();
    }
    _tickTimer?.cancel();
    _ampSub?.cancel();
    setState(() => phase = _DictationPhase.sending);

    try {
      final recordedPath = await _recorder.stop() ?? _activePath;
      final dreamId = _activeDreamId ?? const Uuid().v4();
      if (recordedPath == null || !await File(recordedPath).exists()) {
        throw StateError('Audio file missing');
      }
      final length = await File(recordedPath).length();
      if (length < 512) {
        await File(recordedPath).delete();
        if (!mounted) return;
        setState(() {
          phase = _DictationPhase.idle;
          elapsed = Duration.zero;
        });
        await dreamNotice(
          context,
          tr(en, 'Запись слишком короткая', 'Recording too short'),
          tr(
            en,
            'Попробуй записать хотя бы пару секунд сна.',
            'Try recording at least a couple of seconds.',
          ),
        );
        return;
      }

      final now = DateTime.now();
      final dream = Dream(
        id: dreamId,
        title: '',
        description: '',
        date: now,
        createdAt: now.toUtc(),
        updatedAt: now.toUtc(),
        source: DreamSource.dictated,
        status: ProcessingStatus.queued,
        localAudioPath: recordedPath,
      );

      final repo = ref.read(repositoryProvider);
      // Save locally first without pushing an empty placeholder dream to the
      // outbox; processAudio uploads the audio directly (and queues it into
      // PendingUploadRows automatically if offline or on weak signal).
      await repo.save(dream, fromSync: true);
      if (!mounted) return;

      final processing = ref.read(processingServiceProvider);
      processing.processAudio(dream, recordedPath);
      context.go('/processing/${dream.id}');
    } catch (_) {
      if (mounted) {
        setState(() => phase = _DictationPhase.idle);
        await dreamNotice(
          context,
          tr(en, 'Не удалось сохранить', 'Could not save'),
          tr(
            en,
            'Запись не сохранилась. Попробуй ещё раз.',
            'The recording was not saved. Please try again.',
          ),
        );
      }
    }
  }

  Future<void> toggle() async {
    if (phase == _DictationPhase.idle) {
      await _startRecording();
    } else if (phase == _DictationPhase.recording ||
        phase == _DictationPhase.paused) {
      await _finishAndSend();
    }
  }

  @override
  Widget build(BuildContext context) {
    final en = ref.watch(englishProvider);
    final recording = phase == _DictationPhase.recording;
    final paused = phase == _DictationPhase.paused;
    final active = recording || paused;
    final sending = phase == _DictationPhase.sending;

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: CupertinoPageScaffold(
        backgroundColor: const Color(0xff05081a),
        child: Material(
          type: MaterialType.transparency,
          child: SafeArea(
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                  child: Row(
                    children: [
                      DreamGlassAction(
                        label: tr(en, 'Закрыть', 'Close'),
                        icon: CupertinoIcons.xmark,
                        onPressed: () async {
                          if (active) await _cancelRecording();
                          if (context.mounted) context.pop();
                        },
                      ),
                      const Spacer(),
                      if (active)
                        DreamGlassAction(
                          label: paused
                              ? tr(en, 'Продолжить', 'Resume')
                              : tr(en, 'Пауза', 'Pause'),
                          icon: paused
                              ? CupertinoIcons.play_fill
                              : CupertinoIcons.pause_fill,
                          onPressed: _togglePause,
                        ),
                    ],
                  ),
                ),
                const Spacer(),
                Semantics(
                  button: true,
                  label: active
                      ? tr(en, 'Остановить и отправить', 'Stop and send')
                      : tr(en, 'Начать запись', 'Start recording'),
                  enabled: !sending,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: sending ? null : toggle,
                    child: _RecordOrb(
                      recording: recording,
                      paused: paused,
                      elapsed: elapsed,
                      level: level,
                      sending: sending,
                      en: en,
                    ),
                  ),
                ),
                const Spacer(),
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: Rhythm.section,
                  ).add(const EdgeInsets.only(bottom: Rhythm.xl)),
                  child: Column(
                    children: [
                      Text(
                        sending
                            ? tr(
                                en,
                                'Сохраняю и отправляю на расшифровку…',
                                'Saving and sending for transcription…',
                              )
                            : paused
                            ? tr(
                                en,
                                'Запись на паузе — нажми на круг, чтобы завершить',
                                'Paused — tap the orb to finish',
                              )
                            : recording
                            ? tr(
                                en,
                                'Говори спокойно — я слышу тебя.\nНажми снова, когда закончишь',
                                'Speak softly — I can hear you.\nTap again when finished',
                              )
                            : tr(
                                en,
                                'Нажми и расскажи сон,\nкак только проснёшься',
                                'Tap and tell your dream\nas soon as you wake',
                              ),
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontFamily: uiFont,
                          fontSize: 16,
                          height: 1.45,
                          color: const Color(0xffd2cef0),
                        ),
                      ),
                      if (!sending) ...[
                        const SizedBox(height: Rhythm.m),
                        Text(
                          tr(
                            en,
                            'Голос расшифруется через ИИ; при слабой сети запись сохранится и уйдёт позже',
                            'AI transcribes your voice; on weak signal it stays saved and uploads automatically',
                          ),
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontFamily: uiFont,
                            fontSize: 13,
                            color: const Color(0xff9c96bf),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _RecordOrb extends StatelessWidget {
  const _RecordOrb({
    required this.recording,
    required this.paused,
    required this.elapsed,
    required this.level,
    required this.sending,
    required this.en,
  });
  final bool recording, paused, sending;
  final Duration elapsed;
  final double level;
  final bool en;

  String get _timeLabel {
    final m = elapsed.inMinutes, s = elapsed.inSeconds % 60;
    return '$m:${s.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final active = recording || paused;
    final dynamicScale = recording ? 1.0 + level * 0.14 : 1.0;
    return SizedBox(
      width: 240,
      height: 240,
      child: Stack(
        alignment: Alignment.center,
        children: [
          if (recording)
            _PulsingHalo(color: const Color(0xffc0acff), level: level)
          else
            Container(
              width: 240,
              height: 240,
              decoration: const BoxDecoration(
                shape: BoxShape.circle,
                gradient: RadialGradient(
                  colors: [Color(0x14120e2e), Color(0x0508081a)],
                ),
              ),
            ),
          AnimatedScale(
            scale: dynamicScale,
            duration: const Duration(milliseconds: 140),
            child: Container(
              width: 108,
              height: 108,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: active
                    ? const Color(0xffc0acff)
                    : const Color(0xff171c3c),
                border: Border.all(
                  color: const Color(0xffc0acff).withValues(alpha: .5),
                  width: 1,
                ),
                boxShadow: recording
                    ? [
                        BoxShadow(
                          color: const Color(
                            0xffc0acff,
                          ).withValues(alpha: .28 + level * .25),
                          blurRadius: 36 + level * 20,
                        ),
                      ]
                    : null,
              ),
              child: Center(
                child: sending
                    ? const CupertinoActivityIndicator(color: Color(0xffc0acff))
                    : active
                    ? Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            _timeLabel,
                            style: const TextStyle(
                              fontSize: 22,
                              letterSpacing: 1,
                              color: Color(0xff05081a),
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 2),
                          const Icon(
                            CupertinoIcons.stop_fill,
                            size: 14,
                            color: Color(0xff05081a),
                          ),
                        ],
                      )
                    : Icon(
                        CupertinoIcons.mic_fill,
                        size: 40,
                        color: const Color(0xffc0acff),
                        semanticLabel: tr(en, 'Записать', 'Record'),
                      ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _PulsingHalo extends StatefulWidget {
  const _PulsingHalo({required this.color, required this.level});
  final Color color;
  final double level;
  @override
  State<_PulsingHalo> createState() => _PulsingHaloState();
}

class _PulsingHaloState extends State<_PulsingHalo>
    with SingleTickerProviderStateMixin {
  late final controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 2000),
  )..repeat();
  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final reduced = MediaQuery.disableAnimationsOf(context);
    if (reduced) {
      return Container(
        width: 240,
        height: 240,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          border: Border.all(color: widget.color.withValues(alpha: .3)),
        ),
      );
    }
    return AnimatedBuilder(
      animation: controller,
      builder: (context, _) {
        final t = controller.value;
        final boost = widget.level * 22;
        return Stack(
          alignment: Alignment.center,
          children: [
            for (final offset in const [.0, .5])
              Container(
                width: 108 + ((t + offset) % 1) * (120 + boost),
                height: 108 + ((t + offset) % 1) * (120 + boost),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: widget.color.withValues(
                      alpha: (.45 + widget.level * .25) * (1 - ((t + offset) % 1)),
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}
