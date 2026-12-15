import 'dart:math' as math;
import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'design.dart';
import 'native_glass.dart';

/// UIKit owns the material and controls on iOS; Flutter owns navigation state.
class DreamTabBar extends StatefulWidget {
  const DreamTabBar({
    super.key,
    required this.index,
    required this.labels,
    required this.onSelected,
    required this.opaque,
  });
  final int index;
  final List<String> labels;
  final ValueChanged<int> onSelected;
  final bool opaque;

  @override
  State<DreamTabBar> createState() => _DreamTabBarState();
}

class _DreamTabBarState extends State<DreamTabBar> {
  MethodChannel? channel;
  double? nativeHeight;

  Map<String, Object> get configuration => {
    'index': widget.index,
    'labels': widget.labels,
    'dark': Theme.of(context).brightness == Brightness.dark,
    'opaque': widget.opaque || MediaQuery.highContrastOf(context),
  };

  @override
  void didUpdateWidget(covariant DreamTabBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    channel?.invokeMethod<void>('update', configuration);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    channel?.invokeMethod<void>('update', configuration);
  }

  @override
  void dispose() {
    channel?.setMethodCallHandler(null);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (usesNativeGlass) {
      return SizedBox(
        height: nativeHeight ?? 84 + MediaQuery.viewPaddingOf(context).bottom,
        child: UiKitView(
          gestureRecognizers: <Factory<OneSequenceGestureRecognizer>>{
            Factory<EagerGestureRecognizer>(EagerGestureRecognizer.new),
          },
          viewType: 'dreamspace/native-tabs',
          creationParams: configuration,
          creationParamsCodec: const StandardMessageCodec(),
          onPlatformViewCreated: (id) {
            if (!mounted) return;
            channel = MethodChannel('dreamspace/native-tabs/$id');
            channel!.setMethodCallHandler((call) async {
              if (mounted && call.method == 'select' && call.arguments is int) {
                widget.onSelected(call.arguments as int);
              } else if (mounted &&
                  call.method == 'height' &&
                  call.arguments is num) {
                final height = (call.arguments as num).toDouble();
                if (height.isFinite &&
                    height >= 44 &&
                    height <= 180 &&
                    height != nativeHeight) {
                  setState(() => nativeHeight = height);
                }
              }
            });
            channel!.invokeMethod<void>('update', configuration);
          },
        ),
      );
    }
    const icons = [
      CupertinoIcons.house,
      CupertinoIcons.book,
      CupertinoIcons.map,
      CupertinoIcons.person,
    ];
    final accent = Theme.of(context).colorScheme.primary;
    return DreamSurface(
      glass: true,
      radius: 30,
      padding: const EdgeInsets.all(4),
      child: Row(
        children: [
          for (var i = 0; i < widget.labels.length; i++)
            Expanded(
              child: Semantics(
                selected: widget.index == i,
                child: CupertinoButton(
                  padding: EdgeInsets.zero,
                  onPressed: () => widget.onSelected(i),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 240),
                    curve: Curves.easeOutCubic,
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    decoration: BoxDecoration(
                      border: widget.index == i
                          ? Border.all(
                              color: accent.withValues(alpha: .35),
                              width: .7,
                            )
                          : null,
                      color: widget.index == i
                          ? accent.withValues(alpha: .16)
                          : null,
                      borderRadius: BorderRadius.circular(25),
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        // Selected items take the tint, unselected stay muted —
                        // the same contrast a native UITabBar draws.
                        AnimatedScale(
                          scale: widget.index == i ? 1.08 : 1,
                          duration: const Duration(milliseconds: 240),
                          curve: Curves.easeOutBack,
                          child: Icon(
                            icons[i],
                            size: 25,
                            color: widget.index == i
                                ? accent
                                : Theme.of(
                                    context,
                                  ).colorScheme.onSurface.withValues(
                                    alpha: .55,
                                  ),
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          widget.labels[i],
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontFamily: uiFont,
                            fontSize: 11,
                            fontWeight: widget.index == i
                                ? FontWeight.w600
                                : FontWeight.w400,
                            color: widget.index == i
                                ? accent
                                : Theme.of(
                                    context,
                                  ).colorScheme.onSurface.withValues(
                                    alpha: .55,
                                  ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Frosted floating stand-in for the native iOS 26 [UITabBar] shown inside
/// [DreamShell] while a child route is sliding in or out, so the bottom menu is
/// immediately visible underneath the dismissing page instead of popping in at
/// the end of the transition.
class DreamTabBarProxy extends StatelessWidget {
  const DreamTabBarProxy({
    super.key,
    required this.index,
    required this.labels,
    required this.opaque,
  });
  final int index;
  final List<String> labels;
  final bool opaque;

  @override
  Widget build(BuildContext context) {
    const icons = [
      CupertinoIcons.house_fill,
      CupertinoIcons.book_fill,
      CupertinoIcons.map_fill,
      CupertinoIcons.person_fill,
    ];
    final light = Theme.of(context).brightness == Brightness.light;
    final solid = opaque || MediaQuery.highContrastOf(context);
    final bottomInset = MediaQuery.viewPaddingOf(context).bottom;
    final activeFg = light ? const Color(0xff1b1730) : Colors.white;
    final inactiveFg = light
        ? const Color(0xff5a5572)
        : Colors.white.withValues(alpha: .64);

    return IgnorePointer(
      child: ExcludeSemantics(
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            18,
            0,
            18,
            math.max(bottomInset - 10, 10),
          ),
          child: Container(
            height: 60,
            padding: const EdgeInsets.all(4),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(30),
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: light
                    ? (solid
                          ? const [Color(0xfff7f5fd), Color(0xffebe6f8)]
                          : const [Color(0xe8ffffff), Color(0xdcece7fa)])
                    : (solid
                          ? const [Color(0xf4222745), Color(0xf4161a32)]
                          : const [Color(0xd2262b4d), Color(0xcc151933)]),
              ),
              border: Border.all(
                color: light
                    ? const Color(0xff6652b8).withValues(alpha: .16)
                    : Colors.white.withValues(alpha: .20),
                width: .7,
              ),
            ),
            child: Row(
              children: [
                for (var i = 0; i < labels.length; i++)
                  Expanded(
                    child: Container(
                      decoration: i == index
                          ? BoxDecoration(
                              borderRadius: BorderRadius.circular(26),
                              color: light
                                  ? const Color(0xff6652b8).withValues(
                                      alpha: .12,
                                    )
                                  : Colors.white.withValues(alpha: .16),
                            )
                          : null,
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(
                            icons[i % icons.length],
                            size: 22,
                            color: i == index ? activeFg : inactiveFg,
                          ),
                          const SizedBox(height: 2),
                          Text(
                            labels[i],
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            textAlign: TextAlign.center,
                            textScaler: TextScaler.noScaling,
                            style: TextStyle(
                              fontFamily: uiFont,
                              fontSize: 10,
                              fontWeight: i == index
                                  ? FontWeight.w600
                                  : FontWeight.w500,
                              color: i == index ? activeFg : inactiveFg,
                            ),
                          ),
                        ],
                      ),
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
