import 'dart:math' as math;
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import '../../core/design.dart';
import '../../core/internal_page.dart';
import '../../models/dream.dart';

class CalendarScreen extends ConsumerStatefulWidget {
  const CalendarScreen({super.key});
  @override
  ConsumerState<CalendarScreen> createState() => _CalendarScreenState();
}

class _CalendarScreenState extends ConsumerState<CalendarScreen> {
  DateTime month = DateTime(DateTime.now().year, DateTime.now().month),
      selected = DateTime.now();
  @override
  Widget build(BuildContext context) => DreamsBuilder(
    builder: (dreams, en) {
      final light = Theme.of(context).brightness == Brightness.light;
      final offset = month.weekday - 1,
          days = DateTime(month.year, month.month + 1, 0).day;
      final entries = dreams
          .where((d) => dateKey(d.date) == dateKey(selected))
          .toList();
      final textExtra = math.max(
        0.0,
        MediaQuery.textScalerOf(context).scale(14) - 14.0,
      );
      return DreamInternalPage(
        title: tr(en, 'Календарь', 'Calendar'),
        subtitle: tr(
          en,
          'Каждая ночь — часть твоей истории',
          'Every night is part of your story',
        ),
        actions: [
          DreamGlassAction(
            label: tr(en, 'Сегодня', 'Today'),
            onPressed: () => setState(() {
              selected = DateTime.now();
              month = DateTime(selected.year, selected.month);
            }),
          ),
        ],
        children: [
          DreamGlassSurface(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 14),
            child: Column(
              children: [
                Row(
                  children: [
                    DreamGlassAction(
                      label: tr(en, 'Предыдущий месяц', 'Previous month'),
                      onPressed: () => setState(
                        () => month = DateTime(month.year, month.month - 1),
                      ),
                      icon: CupertinoIcons.chevron_left,
                    ),
                    Expanded(
                      child: Text(
                        DateFormat('LLLL yyyy', en ? 'en' : 'ru').format(month),
                        textAlign: TextAlign.center,
                        style: display(19).copyWith(
                          color: Theme.of(context).colorScheme.onSurface,
                        ),
                      ),
                    ),
                    DreamGlassAction(
                      label: tr(en, 'Следующий месяц', 'Next month'),
                      onPressed: () => setState(
                        () => month = DateTime(month.year, month.month + 1),
                      ),
                      icon: CupertinoIcons.chevron_right,
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    for (final d
                        in en
                            ? ['M', 'T', 'W', 'T', 'F', 'S', 'S']
                            : ['Пн', 'Вт', 'Ср', 'Чт', 'Пт', 'Сб', 'Вс'])
                      Expanded(
                        child: Text(
                          d,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w500,
                            color: InternalStyle.muted(context),
                          ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                GridView.builder(
                  padding: EdgeInsets.zero,
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  itemCount: ((days + offset) / 7).ceil() * 7,
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: 7,
                    mainAxisExtent: 46 + textExtra,
                  ),
                  itemBuilder: (context, i) {
                    final day = i - offset + 1;
                    if (day < 1 || day > days) return const SizedBox.shrink();
                    final date = DateTime(month.year, month.month, day),
                        items = dreams
                            .where(
                              (d) =>
                                  dateKey(d.date) ==
                                  dateKey(
                                    DateTime(month.year, month.month, day),
                                  ),
                            )
                            .toList();
                    final isSelected = dateKey(date) == dateKey(selected);
                    return Semantics(
                      button: true,
                      label: '${formatDate(date, en)}, ${items.length}',
                      selected: isSelected,
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () {
                          dreamSelection(ref);
                          setState(() => selected = date);
                        },
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Container(
                              width: 34 + textExtra * .6,
                              height: 34 + textExtra * .6,
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                border: isSelected
                                    ? Border.all(
                                        color: InternalStyle.accent(context),
                                        width: 1.2,
                                      )
                                    : null,
                                color: isSelected
                                    ? Palette.accentDeep.withValues(
                                        alpha: light ? .18 : .42,
                                      )
                                    : null,
                              ),
                              child: Text(
                                '$day',
                                style: TextStyle(
                                  fontSize: 14,
                                  fontWeight: isSelected
                                      ? FontWeight.w600
                                      : FontWeight.w400,
                                  color: Theme.of(context).colorScheme.onSurface,
                                ),
                              ),
                            ),
                            const SizedBox(height: 3),
                            SizedBox(
                              height: 6,
                              child: Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  for (final d in items.take(3))
                                    Container(
                                      width: 4.5,
                                      height: 4.5,
                                      margin: const EdgeInsets.symmetric(
                                        horizontal: 1,
                                      ),
                                      decoration: BoxDecoration(
                                        shape: BoxShape.circle,
                                        color: moodColor(d.mood, light: light),
                                      ),
                                    ),
                                  if (items.length > 3)
                                    Text(
                                      '+',
                                      textScaler: TextScaler.noScaling,
                                      style: TextStyle(
                                        fontSize: 11,
                                        height: .7,
                                        color: InternalStyle.muted(context),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ],
            ),
          ),
          const SizedBox(height: 20),
          SectionTitle(formatDate(selected, en)),
          if (entries.isEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 18),
              child: Text(
                tr(
                  en,
                  'В эту ночь ещё нет записей.',
                  'No dreams recorded for this night.',
                ),
                style: TextStyle(
                  fontSize: 15,
                  color: InternalStyle.muted(context),
                ),
              ),
            ),
          for (final d in entries) DreamCard(d, en: en),
          if (!selected.isAfter(DateTime.now()))
            DreamButton(
              label: tr(en, 'Добавить сон', 'Add Dream'),
              onPressed: () =>
                  context.push('/record?date=${dateKey(selected)}'),
            ),
        ],
      );
    },
  );
}
