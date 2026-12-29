/// 现状的几种说法:列表里的一行、展签里的一行和下面的说明。
library;

import 'package:flutter/material.dart';

import '../design/museum_tokens.dart';
import '../design/tokens.dart';
import '../museum/museum_models.dart';
import '../museum/museum_rules.dart';

/// 列表里「⊘ 3 楼被屏蔽」那一行;论坛上还在的没有。
({String text, Color color, bool gone})? museumListState(
  AppTokens t,
  MuseumEntry entry,
) {
  final status = entry.status;
  return switch (status.state) {
    MuseumStatusState.ok => null,
    MuseumStatusState.part => (
      text: '${status.blocked} 楼被屏蔽',
      color: MuseumTokens.amber(t),
      gone: false,
    ),
    MuseumStatusState.banned => (
      text: '整帖被屏蔽',
      color: MuseumTokens.danger(t),
      gone: false,
    ),
    MuseumStatusState.gone => (
      text: '已在论坛消失',
      color: MuseumTokens.danger(t),
      gone: true,
    ),
  };
}

/// 展签的「现状」:前半句带颜色,[tail] 是时间。没核对过返回 null。
({String head, Color color, String tail, String? note})? museumLabelState(
  AppTokens t,
  MuseumEntry entry, {
  DateTime? now,
}) {
  final status = entry.status;
  final checked = status.checkedAt;
  if (checked == null) return null;
  final found = status.foundAt == null
      ? ''
      : ' · ${museumAgo(status.foundAt!, now: now)}发现';
  final day = museumDay(entry.archivedAt, now: now);
  return switch (status.state) {
    MuseumStatusState.ok => (
      head: '论坛上还在',
      color: t.text2,
      tail: ' · ${museumAgo(checked, now: now)}核对',
      note: null,
    ),
    MuseumStatusState.part => (
      head: '论坛上有 ${status.blocked} 楼被屏蔽',
      color: MuseumTokens.amber(t),
      tail: found,
      note: null,
    ),
    MuseumStatusState.banned => (
      head: '论坛上整帖${museumBlockedBy(status.reason)}',
      color: MuseumTokens.danger(t),
      tail: found,
      note: '下面是 $day 入藏时的原文。以后补存也不会用屏蔽后的版本覆盖它。',
    ),
    MuseumStatusState.gone => (
      head: '论坛上已看不到',
      color: MuseumTokens.danger(t),
      tail: found,
      note: '帖子被删了，或者移进了你看不到的版块。下面是 $day 入藏时的样子。',
    ),
  };
}
