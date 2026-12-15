import 'dart:ui';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../data/providers.dart';
import 'asset_precache.dart';
import 'design.dart';
import 'native_glass.dart';
import 'native_presentations.dart';

abstract final class InternalStyle {
  static const gutter = 20.0, radius = DreamRadius.card, maxWidth = 620.0;
  static Color muted(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark
      ? Palette.secondary
      : const Color(0xff524e6b);
  static Color accent(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark
      ? Palette.lavender
      : const Color(0xff5c3ec4);
  static Color destructive(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark
      ? Palette.destructiveDark
      : Palette.destructiveLight;
}

/// Exposes whether the persistent bottom Tab Bar is visible behind the current
/// route so nested branch pages reserve bottom scroll clearance automatically.
class DreamTabBarScope extends InheritedWidget {
  const DreamTabBarScope({
    super.key,
    required this.visible,
    required super.child,
  });
  final bool visible;

  static bool of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<DreamTabBarScope>()?.visible ??
      false;

  @override
  bool updateShouldNotify(DreamTabBarScope oldWidget) =>
      visible != oldWidget.visible;
}

void dreamSelection(WidgetRef ref) {
  if (ref.read(settingsProvider)['haptics'] != 'false') {
    HapticFeedback.selectionClick();
  }
}

enum DreamGlass { panel, control, navigation, modal, selected }

class DreamGlassSurface extends ConsumerWidget {
  const DreamGlassSurface({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(16),
    this.radius = InternalStyle.radius,
    this.preset = DreamGlass.panel,
    this.onTap,
  });
  final Widget child;
  final EdgeInsetsGeometry padding;
  final double radius;
  final DreamGlass preset;
  final VoidCallback? onTap;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final light = Theme.of(context).brightness == Brightness.light;
    final opaque =
        ref.watch(settingsProvider)['opaque'] == 'true' ||
        MediaQuery.highContrastOf(context);
    final selected = preset == DreamGlass.selected;
    final border = BorderRadius.circular(radius);
    // Two-layer Liquid Glass rule: content panels (`DreamGlass.panel`) are clean
    // elevated opaque surfaces, never glass/blur. Only floating navigation,
    // controls, and modals carry Liquid Glass (`UIGlassEffect`).
    final isContentPanel = preset == DreamGlass.panel;
    final useRealGlass = !isContentPanel && usesNativeGlass && !opaque;
    final tint = DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: border,
        gradient: isContentPanel
            ? LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: light
                    ? const [Color(0xf7ffffff), Color(0xf2f4f0fc)]
                    : const [Color(0xeb191e3e), Color(0xf010142c)],
              )
            : LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: light
                    ? [
                        Colors.white.withValues(
                          alpha: opaque
                              ? .98
                              : useRealGlass
                              ? .32
                              : .82,
                        ),
                        const Color(0xffe9e4f7).withValues(
                          alpha: opaque
                              ? .96
                              : useRealGlass
                              ? .22
                              : .74,
                        ),
                      ]
                    : [
                        (selected ? const Color(0xff6b44d6) : Colors.white)
                            .withValues(
                              alpha: opaque
                                  ? (selected ? .94 : .12)
                                  : useRealGlass
                                  ? (selected ? .32 : .06)
                                  : (selected ? .58 : .09),
                            ),
                        Palette.surface.withValues(
                          alpha: opaque
                              ? .98
                              : useRealGlass
                              ? (selected ? .26 : .22)
                              : (selected ? .80 : .70),
                        ),
                      ],
              ),
        border: Border.all(
          color: selected
              ? InternalStyle.accent(context).withValues(alpha: opaque ? .85 : .65)
              : light
              ? InternalStyle.accent(context).withValues(
                  alpha: isContentPanel
                      ? .12
                      : opaque
                      ? .45
                      : .16,
                )
              : Colors.white.withValues(
                  alpha: isContentPanel
                      ? .11
                      : opaque
                      ? .24
                      : .16,
                ),
          width: selected ? .9 : .65,
        ),
        boxShadow: isContentPanel && light
            ? [
                BoxShadow(
                  color: const Color(0xff231b4a).withValues(alpha: .05),
                  blurRadius: 18,
                  offset: const Offset(0, 6),
                ),
              ]
            : null,
      ),
      child: Padding(padding: padding, child: child),
    );
    Widget content;
    if (useRealGlass) {
      content = NativeGlassBackdrop(
        radius: radius,
        clear: preset == DreamGlass.navigation,
        child: tint,
      );
    } else if (!isContentPanel && !opaque) {
      content = ClipRRect(
        borderRadius: border,
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
          child: tint,
        ),
      );
    } else {
      content = ClipRRect(borderRadius: border, child: tint);
    }
    if (onTap != null) {
      content = CupertinoButton(
        padding: EdgeInsets.zero,
        onPressed: () {
          dreamSelection(ref);
          onTap!();
        },
        child: content,
      );
    }
    return DefaultTextStyle.merge(
      style: TextStyle(
        color: Theme.of(context).colorScheme.onSurface,
        fontFamily: uiFont,
      ),
      child: content,
    );
  }
}

class DreamGlassAction extends ConsumerWidget {
  const DreamGlassAction({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
    this.prominent = false,
    this.glass = true,
  });
  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;
  final bool prominent;
  final bool glass;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (usesNativeGlass) {
      return NativeGlassButton(
        label: label,
        icon: icon,
        prominent: prominent,
        glass: glass,
        onPressed: onPressed == null
            ? null
            : () {
                dreamSelection(ref);
                onPressed!();
              },
      );
    }
    final inner = CupertinoButton(
      padding: icon == null
          ? const EdgeInsets.symmetric(horizontal: 14, vertical: 10)
          : EdgeInsets.zero,
      minimumSize: const Size(44, 44),
      onPressed: onPressed == null
          ? null
          : () {
              dreamSelection(ref);
              onPressed!();
            },
      child: icon == null
          ? Text(
              label,
              style: TextStyle(
                fontSize: 14,
                fontWeight: prominent ? FontWeight.w600 : FontWeight.w500,
                color: prominent
                    ? Colors.white
                    : Theme.of(context).colorScheme.onSurface,
              ),
            )
          : Icon(
              icon,
              size: 19,
              color: prominent
                  ? Colors.white
                  : Theme.of(context).colorScheme.onSurface,
            ),
    );
    return Tooltip(
      message: label,
      child: Opacity(
        opacity: onPressed == null ? .45 : 1,
        child: !glass
            ? inner
            : prominent
            ? DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(25),
                  gradient: const LinearGradient(
                    colors: [Palette.accentDeep, Palette.accentDeepEnd],
                  ),
                  border: Border.all(
                    color: Colors.white.withValues(alpha: .28),
                    width: .7,
                  ),
                ),
                child: inner,
              )
            : DreamGlassSurface(
                padding: EdgeInsets.zero,
                radius: 25,
                preset: DreamGlass.control,
                child: inner,
              ),
      ),
    );
  }
}

class DreamInternalHeader extends StatelessWidget {
  const DreamInternalHeader({
    super.key,
    required this.title,
    this.actions = const [],
    this.onBack,
    this.backLabel,
    this.compact = false,
    this.modal = false,
    this.titleSize,
  });
  final String title;
  final List<Widget> actions;
  final VoidCallback? onBack;
  final String? backLabel;
  final bool compact;
  final bool modal;
  final double? titleSize;

  List<Widget> _buildTrailing(BuildContext context) {
    if (actions.length > 1 &&
        actions.every((a) => a is DreamGlassAction && a.icon != null && !a.prominent)) {
      return [
        DreamGlassSurface(
          preset: DreamGlass.navigation,
          padding: const EdgeInsets.symmetric(horizontal: 2),
          radius: 25,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final a in actions)
                DreamGlassAction(
                  label: (a as DreamGlassAction).label,
                  onPressed: a.onPressed,
                  icon: a.icon,
                  prominent: a.prominent,
                  glass: false,
                ),
            ],
          ),
        ),
      ];
    }
    return [
      for (var i = 0; i < actions.length; i++) ...[
        if (i > 0) const SizedBox(width: 8),
        actions[i],
      ],
    ];
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(
      horizontal: InternalStyle.gutter,
      vertical: 8,
    ),
    child: LayoutBuilder(
      builder: (context, c) {
        final back = DreamGlassAction(
          label: backLabel ??
              (modal
                  ? MaterialLocalizations.of(context).closeButtonTooltip
                  : MaterialLocalizations.of(context).backButtonTooltip),
          icon: modal ? CupertinoIcons.xmark : CupertinoIcons.back,
          onPressed:
              onBack ??
              () {
                if (context.canPop()) {
                  context.pop();
                } else {
                  context.go('/home');
                }
              },
        );
        final trailing = _buildTrailing(context);
        final large = MediaQuery.textScalerOf(context).scale(16) > 22;
        final resolvedSize =
            titleSize ??
            (compact || actions.isNotEmpty
                ? 20.0
                : c.maxWidth < 340
                ? 24.0
                : 26.0);
        final titleWidget = Text(
          title,
          textAlign: TextAlign.center,
          maxLines: !large && actions.isNotEmpty ? 1 : null,
          softWrap: large || actions.isEmpty,
          overflow: !large && actions.isNotEmpty ? TextOverflow.visible : null,
          style: display(resolvedSize).copyWith(
            color: Theme.of(context).colorScheme.onSurface,
          ),
        );
        if (large || (c.maxWidth < 350 && actions.length > 1)) {
          return Column(
            children: [
              Row(
                children: [
                  back,
                  const SizedBox(width: 8),
                  Expanded(
                    child: Align(
                      alignment: Alignment.centerRight,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          for (var i = 0; i < trailing.length; i++) ...[
                            if (i > 0) const SizedBox(width: 8),
                            Flexible(child: trailing[i]),
                          ],
                        ],
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              titleWidget,
            ],
          );
        }
        if (actions.isNotEmpty) {
          return Row(
            children: [
              back,
              const SizedBox(width: 10),
              Expanded(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.center,
                  child: titleWidget,
                ),
              ),
              const SizedBox(width: 10),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: trailing,
              ),
            ],
          );
        }
        return Stack(
          alignment: Alignment.center,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 58),
              child: titleWidget,
            ),
            Align(alignment: Alignment.centerLeft, child: back),
          ],
        );
      },
    ),
  );
}

class DreamInternalPage extends ConsumerWidget {
  const DreamInternalPage({
    super.key,
    required this.title,
    required this.children,
    this.subtitle,
    this.actions = const [],
    this.onBack,
    this.backLabel,
    this.compact = false,
    this.modal = false,
    this.titleSize,
    this.hero,
    this.extendHeroBehindHeader = false,
  });
  final String title;
  final String? subtitle, backLabel;
  final List<Widget> children, actions;
  final VoidCallback? onBack;
  final bool compact;
  final bool modal;
  final double? titleSize;
  final Widget? hero;
  final bool extendHeroBehindHeader;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final light = Theme.of(context).brightness == Brightness.light;
    final hasTabBar = DreamTabBarScope.of(context);
    final topInset = MediaQuery.paddingOf(context).top;
    final largeText = MediaQuery.textScalerOf(context).scale(16) > 22;
    final headerClearance = topInset + (largeText ? 114.0 : 68.0);
    final bottomClearance =
        MediaQuery.viewPaddingOf(context).bottom + (hasTabBar ? 118.0 : 36.0);
    final header = Semantics(
      sortKey: const OrdinalSortKey(0),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(
            maxWidth: InternalStyle.maxWidth,
          ),
          child: DreamInternalHeader(
            title: title,
            actions: actions,
            onBack: onBack,
            backLabel: backLabel,
            compact: compact,
            modal: modal,
            titleSize: titleSize,
          ),
        ),
      ),
    );
    final scroll = Semantics(
      sortKey: const OrdinalSortKey(1),
      child: CustomScrollView(
        key: PageStorageKey('internal-$title'),
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        physics: const BouncingScrollPhysics(
          parent: AlwaysScrollableScrollPhysics(),
        ),
        slivers: [
          if (hero != null) SliverToBoxAdapter(child: hero),
          SliverPadding(
            padding: EdgeInsets.fromLTRB(
              InternalStyle.gutter,
              extendHeroBehindHeader && hero != null
                  ? 8
                  : (hero != null ? 16 : headerClearance + 4),
              InternalStyle.gutter,
              bottomClearance,
            ),
            sliver: SliverList.list(
              children: [
                if (subtitle != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 24),
                    child: Text(
                      subtitle!,
                      style: TextStyle(
                        fontSize: 16,
                        height: 1.4,
                        color: InternalStyle.muted(context),
                      ),
                    ),
                  ),
                for (final child in children)
                  Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(
                        maxWidth: InternalStyle.maxWidth - 44,
                      ),
                      child: SizedBox(width: double.infinity, child: child),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
    final edgeBg = light ? const Color(0xfff3f1fa) : Palette.night;
    return CupertinoPageScaffold(
      backgroundColor: Colors.transparent,
      child: Material(
        type: MaterialType.transparency,
        child: Stack(
          children: [
            Positioned.fill(
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        Palette.night.withValues(alpha: light ? .04 : .12),
                        Colors.transparent,
                        Palette.night.withValues(alpha: light ? .03 : .08),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              height: 260,
              child: IgnorePointer(
                child: ExcludeSemantics(
                  child: RepaintBoundary(
                    child: ShaderMask(
                      blendMode: BlendMode.dstIn,
                      shaderCallback: (r) => const LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [
                          Colors.transparent,
                          Color(0x40ffffff),
                          Color(0xc8ffffff),
                          Colors.white,
                        ],
                        stops: [0.0, 0.32, 0.68, 1.0],
                      ).createShader(r),
                      child: Opacity(
                        opacity: light ? .12 : .4,
                        child: Image.asset(
                          'assets/profile/profile_landscape.png',
                          fit: BoxFit.cover,
                          alignment: Alignment.centerRight,
                          cacheWidth: DreamImageCache.profileLandscapeWidth,
                          gaplessPlayback: true,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            // Always compose the scroll view before the floating Liquid Glass
            // header so content scrolls smoothly underneath with a feathered
            // top Scroll Edge Effect and native controls stay top hit-testable.
            Positioned.fill(child: scroll),
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  Positioned(
                    top: 0,
                    left: 0,
                    right: 0,
                    bottom: -18,
                    child: IgnorePointer(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: extendHeroBehindHeader && hero != null
                                ? (light
                                      ? [
                                          edgeBg.withValues(alpha: .88),
                                          edgeBg.withValues(alpha: .60),
                                          edgeBg.withValues(alpha: 0),
                                        ]
                                      : [
                                          edgeBg.withValues(alpha: .52),
                                          edgeBg.withValues(alpha: .22),
                                          edgeBg.withValues(alpha: 0),
                                        ])
                                : [
                                    edgeBg.withValues(alpha: .92),
                                    edgeBg.withValues(alpha: .72),
                                    edgeBg.withValues(alpha: 0),
                                  ],
                            stops: const [0.0, 0.62, 1.0],
                          ),
                        ),
                      ),
                    ),
                  ),
                  SafeArea(bottom: false, child: header),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class DreamIconBubble extends StatelessWidget {
  const DreamIconBubble(this.icon, {super.key, this.color});
  final IconData icon;
  final Color? color;
  @override
  Widget build(BuildContext context) {
    final light = Theme.of(context).brightness == Brightness.light;
    final rawTint = color ?? InternalStyle.accent(context);
    final tint = light
        ? (Color.lerp(rawTint, Colors.black, .24) ?? rawTint)
        : rawTint;
    return Container(
      width: 30,
      height: 30,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(8),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            tint.withValues(alpha: light ? .18 : .28),
            tint.withValues(alpha: light ? .09 : .14),
          ],
        ),
        border: Border.all(
          color: tint.withValues(alpha: light ? .26 : .34),
          width: .65,
        ),
      ),
      child: Icon(icon, size: 17, color: tint),
    );
  }
}

class DreamSettingsRow extends ConsumerWidget {
  const DreamSettingsRow({
    super.key,
    required this.icon,
    required this.title,
    this.subtitle,
    this.trailing,
    this.onTap,
    this.child,
    this.iconColor,
    this.destructive = false,
  });
  final IconData icon;
  final String title;
  final String? subtitle;
  final Widget? trailing, child;
  final VoidCallback? onTap;
  final Color? iconColor;
  final bool destructive;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tint = destructive ? InternalStyle.destructive(context) : iconColor;
    final content = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              DreamIconBubble(icon, color: tint),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w500,
                        height: 1.25,
                        fontFamily: uiFont,
                        color: destructive
                            ? InternalStyle.destructive(context)
                            : Theme.of(context).colorScheme.onSurface,
                      ),
                    ),
                    if (subtitle != null) ...[
                      const SizedBox(height: 3),
                      Text(
                        subtitle!,
                        style: TextStyle(
                          fontSize: 13,
                          height: 1.35,
                          fontFamily: uiFont,
                          color: InternalStyle.muted(context),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              if (trailing != null &&
                  MediaQuery.textScalerOf(context).scale(16) <= 22) ...[
                const SizedBox(width: 10),
                trailing!,
              ],
            ],
          ),
          if (trailing != null &&
              MediaQuery.textScalerOf(context).scale(16) > 22)
            Align(alignment: Alignment.centerRight, child: trailing!),
          if (child != null) ...[const SizedBox(height: 12), child!],
        ],
      ),
    );
    return onTap == null
        ? content
        : CupertinoButton(
            padding: EdgeInsets.zero,
            onPressed: () {
              dreamSelection(ref);
              onTap!();
            },
            child: content,
          );
  }
}

class DreamSettingsSection extends StatelessWidget {
  const DreamSettingsSection({
    super.key,
    this.title,
    this.icon,
    required this.children,
  });
  final String? title;
  final IconData? icon;
  final List<Widget> children;
  @override
  Widget build(BuildContext context) {
    final light = Theme.of(context).brightness == Brightness.light;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (title != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 0, 14, 8),
            child: Row(
              children: [
                if (icon != null) ...[
                  Icon(icon, size: 15, color: InternalStyle.muted(context)),
                  const SizedBox(width: 7),
                ],
                Expanded(
                  child: Text(
                    title!.toUpperCase(),
                    style: TextStyle(
                      fontFamily: uiFont,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      letterSpacing: .45,
                      color: InternalStyle.muted(context),
                    ),
                  ),
                ),
              ],
            ),
          ),
        DreamGlassSurface(
          padding: EdgeInsets.zero,
          child: Column(
            children: [
              for (var i = 0; i < children.length; i++) ...[
                if (i > 0)
                  Divider(
                    height: .5,
                    thickness: .5,
                    indent: 56,
                    endIndent: 0,
                    color: light
                        ? Colors.black.withValues(alpha: .08)
                        : Colors.white.withValues(alpha: .10),
                  ),
                children[i],
              ],
            ],
          ),
        ),
      ],
    );
  }
}

class DreamGlassSwitch extends ConsumerWidget {
  const DreamGlassSwitch({
    super.key,
    required this.value,
    required this.onChanged,
    required this.label,
  });
  final bool value;
  final ValueChanged<bool>? onChanged;
  final String label;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (usesNativeGlass) {
      return NativeGlassControl(
        kind: 'switch',
        properties: {
          'label': label,
          'value': value,
          'enabled': onChanged != null,
        },
        sizingChild: const SizedBox(width: 58, height: 48),
        onChanged: (next) {
          if (onChanged != null && next is bool) {
            dreamSelection(ref);
            onChanged!(next);
          }
        },
      );
    }
    final reduced =
        ref.watch(settingsProvider)['animations'] == 'reduced' ||
        MediaQuery.disableAnimationsOf(context);
    return Semantics(
      label: label,
      toggled: value,
      enabled: onChanged != null,
      child: CupertinoButton(
        padding: const EdgeInsets.symmetric(vertical: 6),
        minimumSize: const Size(52, 44),
        onPressed: onChanged == null
            ? null
            : () {
                dreamSelection(ref);
                onChanged!(!value);
              },
        child: AnimatedContainer(
          duration: Duration(milliseconds: reduced ? 0 : 210),
          curve: Curves.easeOutCubic,
          width: 51,
          height: 31,
          padding: const EdgeInsets.all(2),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            color: value
                ? InternalStyle.accent(context)
                : (Theme.of(context).brightness == Brightness.light
                      ? Colors.black.withValues(alpha: .16)
                      : Colors.white.withValues(alpha: .18)),
            border: Border.all(
              color: value
                  ? InternalStyle.accent(context).withValues(alpha: .85)
                  : (Theme.of(context).brightness == Brightness.light
                        ? Colors.black.withValues(alpha: .10)
                        : Colors.white.withValues(alpha: .16)),
              width: .6,
            ),
          ),
          child: AnimatedAlign(
            duration: Duration(milliseconds: reduced ? 0 : 210),
            curve: Curves.easeOutCubic,
            alignment: value ? Alignment.centerRight : Alignment.centerLeft,
            child: Container(
              width: 27,
              height: 27,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: Colors.white,
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: .22),
                    blurRadius: 4,
                    offset: const Offset(0, 1.5),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class DreamSegmentedControl<T> extends ConsumerWidget {
  const DreamSegmentedControl({
    super.key,
    required this.value,
    required this.options,
    required this.onChanged,
  });
  final T value;
  final Map<T, String> options;
  final ValueChanged<T>? onChanged;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (usesNativeGlass) {
      return LayoutBuilder(
        builder: (context, constraints) {
          final labels = options.values.toList();
          final keys = options.keys.toList();
          final scale = MediaQuery.textScalerOf(context);
          var longest = 0.0;
          for (final label in labels) {
            final painter = TextPainter(
              text: TextSpan(
                text: label,
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w500,
                ),
              ),
              textDirection: Directionality.of(context),
              textScaler: scale,
            )..layout();
            if (painter.width > longest) longest = painter.width;
            painter.dispose();
          }
          // System segments cannot wrap. At accessibility sizes, use wrapping
          // native choices so neither translations nor large type get truncated.
          if ((longest + 28) * labels.length <= constraints.maxWidth) {
            return NativeGlassControl(
              kind: 'segments',
              properties: {
                'labels': labels,
                'index': keys.indexOf(value),
                'enabled': onChanged != null,
              },
              sizingChild: SizedBox(
                width: constraints.maxWidth,
                height: scale.scale(14) + 28,
              ),
              onChanged: (next) {
                if (onChanged != null &&
                    next is int &&
                    next >= 0 &&
                    next < keys.length) {
                  dreamSelection(ref);
                  onChanged!(keys[next]);
                }
              },
            );
          }
          return Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final entry in options.entries)
                NativeGlassButton(
                  label: entry.value,
                  selected: entry.key == value,
                  prominent: entry.key == value,
                  onPressed: onChanged == null
                      ? null
                      : () {
                          dreamSelection(ref);
                          onChanged!(entry.key);
                        },
                ),
            ],
          );
        },
      );
    }
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final entry in options.entries)
          Semantics(
            selected: entry.key == value,
            child: CupertinoButton(
              padding: EdgeInsets.zero,
              onPressed: onChanged == null
                  ? null
                  : () {
                      dreamSelection(ref);
                      onChanged!(entry.key);
                    },
              child: AnimatedContainer(
                duration: Duration(
                  milliseconds:
                      MediaQuery.disableAnimationsOf(context) ||
                          ref.watch(settingsProvider)['animations'] == 'reduced'
                      ? 0
                      : 200,
                ),
                constraints: const BoxConstraints(minHeight: 44),
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 12,
                ),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(22),
                  color: InternalStyle.accent(
                    context,
                  ).withValues(alpha: entry.key == value ? .28 : .05),
                  border: Border.all(
                    color: InternalStyle.accent(
                      context,
                    ).withValues(alpha: entry.key == value ? .85 : .25),
                  ),
                  boxShadow: entry.key == value
                      ? [
                          BoxShadow(
                            color: InternalStyle.accent(
                              context,
                            ).withValues(alpha: .13),
                            blurRadius: 12,
                          ),
                        ]
                      : [],
                ),
                child: Text(
                  entry.value,
                  style: TextStyle(
                    fontFamily: uiFont,
                    fontSize: 14,
                    fontWeight: entry.key == value
                        ? FontWeight.w600
                        : FontWeight.w500,
                    color: Theme.of(context).colorScheme.onSurface,
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

Future<void> dreamNotice(BuildContext context, String title, String message) =>
    dreamAlert(
      context,
      title: title,
      message: message,
      closeLabel: MaterialLocalizations.of(context).okButtonLabel,
    );

Future<DateTime?> dreamDatePicker(
  BuildContext context, {
  required DateTime initial,
  required bool en,
  CupertinoDatePickerMode mode = CupertinoDatePickerMode.dateAndTime,
  DateTime? maximumDate,
}) async {
  if (usesNativeGlass) {
    final selected = await nativePresentations.invokeMethod<int>('date', {
      ...presentationStyle(context),
      'initial': initial.millisecondsSinceEpoch,
      'mode': mode.name,
      if (maximumDate != null) 'maximum': maximumDate.millisecondsSinceEpoch,
    });
    return selected == null
        ? null
        : DateTime.fromMillisecondsSinceEpoch(selected);
  }
  var selected = initial;
  return showCupertinoModalPopup<DateTime>(
    context: context,
    builder: (ctx) => DreamGlassSheet(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              CupertinoButton(
                onPressed: () => Navigator.pop(ctx),
                child: Text(tr(en, 'Отмена', 'Cancel')),
              ),
              CupertinoButton(
                onPressed: () => Navigator.pop(ctx, selected),
                child: Text(tr(en, 'Готово', 'Done')),
              ),
            ],
          ),
          SizedBox(
            height: 216,
            child: CupertinoDatePicker(
              initialDateTime: initial,
              minimumDate: mode == CupertinoDatePickerMode.time
                  ? null
                  : DateTime(1900),
              maximumDate: maximumDate,
              mode: mode,
              use24hFormat: true,
              onDateTimeChanged: (v) => selected = v,
            ),
          ),
        ],
      ),
    ),
  );
}

class DreamProgressBar extends StatelessWidget {
  const DreamProgressBar({
    super.key,
    required this.value,
    this.color,
    this.height = 6,
  });
  final double value;
  final Color? color;
  final double height;
  @override
  Widget build(BuildContext context) {
    final light = Theme.of(context).brightness == Brightness.light;
    final fill = color ?? InternalStyle.accent(context);
    return LayoutBuilder(
      builder: (context, constraints) => Container(
        height: height,
        width: double.infinity,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(height / 2),
          color: light
              ? Colors.black.withValues(alpha: .08)
              : Colors.white.withValues(alpha: .10),
        ),
        alignment: Alignment.centerLeft,
        child: Container(
          height: height,
          width: constraints.maxWidth * value.clamp(0.0, 1.0),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(height / 2),
            color: fill,
          ),
        ),
      ),
    );
  }
}

class DreamGlassSheet extends StatelessWidget {
  const DreamGlassSheet({super.key, required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) => Material(
    type: MaterialType.transparency,
    child: Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: DreamGlassSurface(
        preset: DreamGlass.modal,
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 16),
        radius: 30,
        child: SafeArea(
          top: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                  color: InternalStyle.muted(context).withValues(alpha: .5),
                  borderRadius: BorderRadius.circular(4),
                ),
              ),
              child,
            ],
          ),
        ),
      ),
    ),
  );
}
