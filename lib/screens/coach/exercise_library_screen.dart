import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../../i18n/i18n.dart';
import '../../services/library_service.dart';
import '../../theme/app_colors.dart';
import '../../widgets/common.dart';
import '../../widgets/demo_sheet.dart';
import '../../widgets/neon_widgets.dart';
import '../../widgets/video_widgets.dart' show pickVideo, canUseCamera;
import '../../widgets/motion.dart';

/// 코치 > 종목 라이브러리: 종목마다 시범 영상 · 자세 포인트
/// 프로그램에 같은 이름 종목이 있으면 애슬릿 운동 화면에 자동으로 보여요
class ExerciseLibraryScreen extends StatefulWidget {
  const ExerciseLibraryScreen({super.key});

  @override
  State<ExerciseLibraryScreen> createState() => _ExerciseLibraryScreenState();
}

class _ExerciseLibraryScreenState extends State<ExerciseLibraryScreen> {
  late Future<List<LibraryItem>> _future = LibraryService.mine();
  String _query = '';

  void _reload() => setState(() => _future = LibraryService.mine());

  Future<void> _edit([LibraryItem? item]) async {
    final saved = await Navigator.of(context).push<bool>(MaterialPageRoute(
      builder: (_) => _LibraryEditScreen(item: item),
    ));
    if (saved == true) _reload();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(tr('종목 라이브러리'))),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _edit(),
        backgroundColor: AppColors.neon,
        foregroundColor: AppColors.onNeon,
        icon: const Icon(Icons.add),
        label: Text(tr('종목 추가')),
      ),
      body: FutureBuilder<List<LibraryItem>>(
        future: _future,
        builder: (context, snap) {
          if (snap.hasError) return ErrorRetry(error: snap.error!, onRetry: _reload);
          if (!snap.hasData) return const LoadingView();
          final q = LibraryService.keyOf(_query);
          final list = snap.data!
              .where((i) => q.isEmpty || LibraryService.keyOf(i.name).contains(q))
              .toList();
          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 96),
            children: [
              MaxWidth(
                width: 640,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    DarkCard(
                      child: Text(
                        tr('종목마다 시범 영상과 자세 포인트를 한 번만 등록해 두세요. 프로그램에 같은 이름의 종목이 있으면 애슬릿의 운동 화면에 "시범·포인트" 버튼이 자동으로 생겨요. (띄어쓰기는 달라도 돼요)'),
                        style: TextStyle(color: AppColors.textMuted),
                      ),
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      decoration: InputDecoration(
                        prefixIcon: const Icon(Icons.search_rounded),
                        hintText: tr('종목 검색'),
                      ),
                      onChanged: (v) => setState(() => _query = v),
                    ),
                    const SizedBox(height: 8),
                    if (snap.data!.isEmpty)
                      Padding(
                        padding: const EdgeInsets.all(24),
                        child: Text(tr('아직 등록한 종목이 없어요.\n오른쪽 아래 "종목 추가"로 시작해 보세요.'),
                            textAlign: TextAlign.center,
                            style: TextStyle(color: AppColors.textMuted)),
                      ),
                    for (final i in list)
                      DarkCard(
                        onTap: () => _edit(i),
                        child: Row(
                          children: [
                            Icon(i.hasVideo ? Icons.smart_display_rounded : Icons.notes_rounded,
                                color: AppColors.neon),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(i.name, style: const TextStyle(fontWeight: FontWeight.w800)),
                                  if (i.cues.isNotEmpty)
                                    Text(i.cues,
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                            color: AppColors.textMuted, fontSize: 13)),
                                ],
                              ),
                            ),
                            IconButton(
                              tooltip: tr('미리보기'),
                              onPressed: () => showDemoSheet(context, i),
                              icon: const Icon(Icons.visibility_rounded),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// 라이브러리 종목 추가·수정
class _LibraryEditScreen extends StatefulWidget {
  const _LibraryEditScreen({this.item});
  final LibraryItem? item;

  @override
  State<_LibraryEditScreen> createState() => _LibraryEditScreenState();
}

class _LibraryEditScreenState extends State<_LibraryEditScreen> {
  late final _name = TextEditingController(text: widget.item?.name ?? '');
  late final _cues = TextEditingController(text: widget.item?.cues ?? '');
  late final _url = TextEditingController(text: widget.item?.videoUrl ?? '');
  XFile? _video;
  bool _removeVideo = false;

  @override
  void dispose() {
    _name.dispose();
    _cues.dispose();
    _url.dispose();
    super.dispose();
  }

  Future<void> _pick(bool camera) async {
    try {
      final f = await pickVideo(camera: camera);
      if (f != null) {
        setState(() {
          _video = f;
          _removeVideo = false;
        });
      }
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e));
    }
  }

  Future<void> _save() async {
    final name = _name.text.trim();
    if (name.isEmpty) {
      showMessage(context, tr('종목 이름을 적어 주세요.'));
      return;
    }
    final url = _url.text.trim();
    if (url.isNotEmpty && !RegExp(r'^https?://').hasMatch(url)) {
      showMessage(context, tr('링크는 http:// 또는 https:// 로 시작해야 해요.'));
      return;
    }
    try {
      await LibraryService.save(
        LibraryItem(
          id: widget.item?.id,
          name: name,
          cues: _cues.text,
          videoPath: widget.item?.videoPath,
          videoUrl: url,
        ),
        newVideo: _video,
        removeVideo: _removeVideo,
      );
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (!mounted) return;
      final msg = e.toString();
      showMessage(
          context,
          msg.contains('duplicate') || msg.contains('23505') // i18n-ignore
              ? tr('이미 같은 이름의 종목이 있어요.')
              : friendlyError(e));
    }
  }

  Future<void> _delete() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('종목 삭제')),
        content: Text(tr('"{0}"을(를) 라이브러리에서 삭제할까요? 시범 영상도 지워져요.', [widget.item!.name])),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('취소'))),
          FilledButton(
              style: FilledButton.styleFrom(backgroundColor: AppColors.danger),
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(tr('삭제'))),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      await LibraryService.delete(widget.item!);
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final hasOld = widget.item?.videoPath != null && !_removeVideo;
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.item == null ? tr('종목 추가') : tr('종목 수정')),
        actions: [
          if (widget.item != null)
            IconButton(
              tooltip: tr('삭제'),
              onPressed: _delete,
              icon: const Icon(Icons.delete_outline_rounded),
            ),
          TextButton(onPressed: _save, child: Text(tr('저장'))),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          MaxWidth(
            width: 640,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  controller: _name,
                  maxLength: 60,
                  decoration: InputDecoration(
                    labelText: tr('종목 이름'),
                    hintText: tr('예) 백 스쿼트 (프로그램에 쓰는 이름과 같게)'),
                  ),
                ),
                TextField(
                  controller: _cues,
                  maxLines: 8,
                  maxLength: 1500,
                  decoration: InputDecoration(
                    labelText: tr('자세 포인트'),
                    alignLabelWithHint: true,
                    hintText: tr('예)\n· 발은 어깨너비, 발끝 15~30° 바깥\n· 숨 들이마시고 복압 → 내려가기\n· 무릎은 발끝 방향, 허리 말리지 않게'),
                  ),
                ),
                SectionTitle(tr('시범 영상')),
                DarkCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (_video != null)
                        Text(tr('새 영상: {0}', [_video!.name]),
                            style: TextStyle(color: AppColors.neon))
                      else if (hasOld)
                        Text(tr('등록된 시범 영상이 있어요.'),
                            style: TextStyle(color: AppColors.neon))
                      else
                        Text(tr('시범 영상 없음'),
                            style: TextStyle(color: AppColors.textMuted)),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          OutlinedButton.icon(
                            onPressed: () => _pick(false),
                            icon: const Icon(Icons.video_library_rounded),
                            label: Text(hasOld || _video != null ? tr('영상 바꾸기') : tr('영상 선택')),
                          ),
                          if (canUseCamera)
                            OutlinedButton.icon(
                              onPressed: () => _pick(true),
                              icon: const Icon(Icons.videocam_rounded),
                              label: Text(tr('촬영')),
                            ),
                          if (hasOld || _video != null)
                            TextButton(
                              onPressed: () => setState(() {
                                _video = null;
                                _removeVideo = widget.item?.videoPath != null;
                              }),
                              child: Text(tr('영상 빼기'),
                                  style: TextStyle(color: AppColors.danger)),
                            ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: _url,
                        keyboardType: TextInputType.url,
                        decoration: InputDecoration(
                          labelText: tr('유튜브 등 영상 링크 (선택)'),
                          hintText: 'https://youtube.com/…',
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(tr('직접 찍은 영상이나 본인 채널 영상을 올려 주세요. 다른 사람 영상은 링크만 걸어 주세요.'),
                          style: TextStyle(color: AppColors.textMuted, fontSize: 12)),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
