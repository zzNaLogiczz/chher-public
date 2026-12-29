/// 长图「挑几楼」:勾选要放进图里的楼。
library;

import 'package:flutter/material.dart';

import '../design/icons.dart';
import '../design/tokens.dart';
import '../design/typography.dart';
import '../models/models.dart';
import '../ui/app_button.dart';
import '../ui/press.dart';
import '../widgets/museum_long_image.dart';

class MuseumPickFloorsPage extends StatefulWidget {
  const MuseumPickFloorsPage({
    super.key,
    required this.posts,
    this.initial = const {},
    this.fits,
  });

  /// 选的这些楼装不装得下一张图。
  final Future<bool> Function(Set<int> pids)? fits;

  final List<Post> posts;
  final Set<int> initial;

  @override
  State<MuseumPickFloorsPage> createState() => _MuseumPickFloorsPageState();
}

class _MuseumPickFloorsPageState extends State<MuseumPickFloorsPage> {
  late final _picked = {...widget.initial};
  var _tooLong = false;
  var _checks = 0;

  @override
  void initState() {
    super.initState();
    if (_picked.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _check());
    }
  }

  Future<void> _check() async {
    final fits = widget.fits;
    if (fits == null || !mounted) return;
    final check = ++_checks;
    var ok = true;
    try {
      ok = _picked.isEmpty || await fits({..._picked});
    } catch (error) {
      // 量不出来就放过去,生成时还会再查一次。
      debugPrint('museum measure: $error');
    }
    if (mounted && check == _checks) setState(() => _tooLong = !ok);
  }

  static String _line(Post post) {
    final text = post.content
        .whereType<TextBlock>()
        .map((block) => block.text)
        .join(' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    if (text.isNotEmpty) return text;
    final images = post.content.whereType<ImageBlock>().length;
    return images > 0 ? '$images 张图' : '';
  }

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    return Scaffold(
      backgroundColor: t.bg,
      appBar: AppBar(title: const Text('挑几楼')),
      body: ListView.builder(
        itemCount: widget.posts.length,
        itemBuilder: (context, index) {
          final post = widget.posts[index];
          final picked = _picked.contains(post.pid);
          final number = post.floorIsKnown ? '#${post.floor} · ' : '';
          return Semantics(
            selected: picked,
            child: PressHighlight(
              semanticLabel: '$number${post.author}',
              onTap: () {
                setState(
                  () =>
                      picked ? _picked.remove(post.pid) : _picked.add(post.pid),
                );
                _check();
              },
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 60),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 20,
                    vertical: 8,
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '$number${post.author}',
                              style: AppType.footnote.copyWith(color: t.text2),
                            ),
                            Text(
                              _line(post),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: AppType.subhead.copyWith(color: t.text),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 12),
                      SizedBox(
                        width: 20,
                        child: picked
                            ? Icon(AppIcons.success, size: 20, color: t.accent)
                            : null,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
        },
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (_tooLong)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Text(
                    museumImageTooLongText,
                    textAlign: TextAlign.center,
                    style: AppType.footnote.copyWith(color: t.text3),
                  ),
                ),
              AppButton(
                label: '选好了 · ${_picked.length} 楼',
                onPressed: _picked.isEmpty || _tooLong
                    ? null
                    : () => Navigator.of(context).pop(_picked),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
