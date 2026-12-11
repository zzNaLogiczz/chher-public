/// 测试包专用：用示例数据打开评分页，看不同分值范围下的样子。
///
/// 只在测试包里出现（见 [AppInfo.isPreview]）。示例不经过论坛：表单在本地
/// 构造，客户端没有任何网络通道，发送只回一句提示，草稿只放在内存里。
library;

import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../data/post_interaction_drafts.dart';
import '../data/post_interaction_repository.dart';
import '../design/rating_tokens.dart';
import '../design/tokens.dart';
import '../design/typography.dart';
import '../models/models.dart';
import '../models/post_interaction.dart';
import '../network/chh_client.dart';
import '../ui/press.dart';
import 'expressive_composer.dart';
import 'post_interaction_sheet.dart';

/// 小区间、只能加分的大区间、可正可负的大区间、今日额度快用完。
const ratingPreviewSamples = <RateScoreType>[
  RateScoreType(
    fieldName: 'score8',
    label: '邪恶指数',
    min: -5,
    max: 5,
    remaining: 30,
  ),
  RateScoreType(
    fieldName: 'score8',
    label: '邪恶指数',
    min: 0,
    max: 30,
    remaining: 90,
  ),
  RateScoreType(
    fieldName: 'score8',
    label: '邪恶指数',
    min: -30,
    max: 30,
    remaining: 90,
  ),
  RateScoreType(
    fieldName: 'score8',
    label: '邪恶指数',
    min: -10,
    max: 10,
    remaining: 6,
  ),
];

const ratingPreviewNotSent = '这是测试包示例，评分没有发送';
const _actor = 'rating-preview';
const _reasons = ['很给力!', '神马都是浮云', '赞一个!', '山寨', '淡定'];

String ratingPreviewLabel(RateScoreType type) =>
    type.remaining < math.max(type.max, -type.min)
    ? '额度剩 ${type.remaining}'
    : type.min == -type.max
    ? '±${type.max}'
    : '${type.min}~${type.max}';

/// Serves one sample form and never reaches the forum: the client has no
/// fetchers, and a rating is answered locally.
class RatingPreviewRepository extends PostInteractionRepository {
  RatingPreviewRepository(this.sample) : super(ChhClient(fetchers: []));
  final RateScoreType sample;
  int sends = 0;

  @override
  Future<PostRateForm> rateForm({
    required int tid,
    required int pid,
    Uri? pageUrl,
  }) async => PostRateForm(
    tid: tid,
    pid: pid,
    action: Uri(),
    pageUrl: Uri(),
    formhash: '',
    sessionIdentity: _actor,
    scoreTypes: [sample],
    reasons: _reasons,
  );

  @override
  Future<PostResult> submitRating({
    required PostRateForm form,
    required Map<String, int> scores,
    String reason = '',
    bool notify = false,
  }) async {
    sends++;
    return const PostResult(PostResultKind.failed, ratingPreviewNotSent);
  }
}

Future<void> showRatingPreviewSheet(
  BuildContext context, {
  required int tid,
  required Post post,
}) => showExpressiveComposerRoute(
  context,
  builder: (_) => RatingPreviewSheet(tid: tid, post: post),
);

class RatingPreviewSheet extends StatefulWidget {
  const RatingPreviewSheet({super.key, required this.tid, required this.post});
  final int tid;
  final Post post;

  @override
  State<RatingPreviewSheet> createState() => _RatingPreviewSheetState();
}

class _RatingPreviewSheetState extends State<RatingPreviewSheet> {
  var _sample = 0;
  // A fresh store per sample, so one range's points never land in another.
  var _drafts = PostInteractionDraftStore();
  late var _repository = RatingPreviewRepository(ratingPreviewSamples[0]);

  void _select(int sample) {
    if (sample == _sample) return;
    setState(() {
      _sample = sample;
      _drafts = PostInteractionDraftStore();
      _repository = RatingPreviewRepository(ratingPreviewSamples[sample]);
    });
  }

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    return PostInteractionSheet(
      key: ValueKey(_sample),
      kind: PostInteractionKind.rating,
      tid: widget.tid,
      post: widget.post,
      repository: _repository,
      sessionIdentity: () => _actor,
      drafts: _drafts,
      notice: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '测试包示例，不会发送到论坛',
            style: AppType.footnote.copyWith(color: t.text2),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final (i, sample) in ratingPreviewSamples.indexed)
                _chip(t, i, ratingPreviewLabel(sample)),
            ],
          ),
        ],
      ),
    );
  }

  Widget _chip(AppTokens t, int index, String label) {
    final selected = index == _sample;
    return Semantics(
      selected: selected,
      child: PressScale(
        key: ValueKey('rating-preview-$index'),
        semanticLabel: label,
        onTap: () => _select(index),
        child: Container(
          constraints: const BoxConstraints(minHeight: RatingTokens.chipHeight),
          padding: RatingTokens.chipPadding,
          decoration: BoxDecoration(
            color: t.surface,
            borderRadius: BorderRadius.circular(RatingTokens.chipRadius),
            border: Border.all(
              color: selected ? t.accent : t.fill,
              width: selected
                  ? RatingTokens.chipSelectedBorder
                  : RatingTokens.chipBorder,
            ),
          ),
          // Hug the label inside a Wrap instead of filling the row.
          child: Align(
            widthFactor: 1,
            heightFactor: 1,
            child: Text(
              label,
              maxLines: 1,
              style: AppType.subhead.copyWith(
                fontSize: RatingTokens.chipSize,
                height: 1.2,
                fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                color: selected ? t.accent : t.text2,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
