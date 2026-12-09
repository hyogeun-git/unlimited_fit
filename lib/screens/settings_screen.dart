import 'package:flutter/foundation.dart' show Uint8List;
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'athlete/my_body_screen.dart';
import 'avatar_crop_screen.dart';
import '../config/app_config.dart';
import '../models/coaching.dart';
import '../services/avatar_service.dart';
import '../services/coaching_service.dart';
import '../services/feedback_service.dart';
import '../services/profile_service.dart';
import 'community/coach_plans_screen.dart';
import '../theme/app_colors.dart';
import '../widgets/common.dart';
import '../widgets/neon_widgets.dart';
import '../i18n/i18n.dart';
import '../i18n/lang_toggle.dart';
import '../widgets/workout_prefs_card.dart';
import 'coach/coach_certs_screen.dart';
import 'coach/exercise_library_screen.dart';
import '../theme/theme_toggle.dart';
import '../widgets/motion.dart';

/// 내 정보 · 코치 활동 설정
class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  MyProfile? _profile;
  Object? _error;
  bool _saving = false;
  final _nameController = TextEditingController();
  final _bioController = TextEditingController();
  final _regionController = TextEditingController();
  final _instagramController = TextEditingController();

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _nameController.dispose();
    _bioController.dispose();
    _regionController.dispose();
    _instagramController.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final p = await ProfileService.fetchMe();
      if (!mounted) return;
      _nameController.text = p.name;
      _bioController.text = p.coachBio;
      _regionController.text = p.coachRegion;
      _instagramController.text = p.instagram;
      setState(() => _profile = p);
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  /// 사진 고르기 → 동그랗게 자르기 → 올리기
  Future<void> _changePhoto() async {
    try {
      final bytes = await AvatarService.pickBytes();
      if (bytes == null || !mounted) return;
      final cropped = await Navigator.of(context).push<Uint8List>(
        MaterialPageRoute(builder: (_) => AvatarCropScreen(bytes: bytes)),
      );
      if (cropped == null || !mounted) return;
      final url = await AvatarService.uploadPng(cropped);
      if (!mounted) return;
      setState(() => _profile!.avatarUrl = url);
      showMessage(context, tr('프로필 사진을 바꿨어요.'));
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e));
    }
  }

  Future<void> _removePhoto() async {
    try {
      await AvatarService.remove();
      if (!mounted) return;
      setState(() => _profile!.avatarUrl = null);
      showMessage(context, tr('프로필 사진을 지웠어요.'));
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e));
    }
  }

  Future<void> _save() async {
    final p = _profile!;
    if (_nameController.text.trim().isEmpty) {
      showMessage(context, tr('이름을 입력해 주세요.'));
      return;
    }
    p.name = _nameController.text;
    p.coachBio = _bioController.text;
    p.coachRegion = _regionController.text;
    final ig = normalizeInstagram(_instagramController.text);
    if (ig.isNotEmpty && !validInstagram(ig)) {
      showMessage(context, tr('인스타그램 아이디는 영문·숫자·마침표(.)·밑줄(_)만 쓸 수 있어요.'));
      return;
    }
    p.instagram = ig;
    _instagramController.text = ig;
    if (p.coachEnabled && !p.coachOnline && !p.coachOffline) {
      showMessage(context, tr('온라인·오프라인 중 하나 이상 선택해 주세요.'));
      return;
    }
    setState(() => _saving = true);
    try {
      await ProfileService.save(p);
      if (!mounted) return;
      showMessage(context, tr('저장했어요.'));
      Navigator.of(context).pop(true);
    } catch (e) {
      if (mounted) showMessage(context, tr('저장하지 못했어요: {0}', [e]));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  /// 베타 의견 보내기
  Future<void> _sendFeedback() async {
    var kind = 'bug';
    final c = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: Text(tr('의견 보내기')),
          content: SizedBox(
            width: 460,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 6,
                  children: [
                    for (final k in [
                      ('bug', tr('🐞 버그·오류')),
                      ('idea', tr('💡 개선 아이디어')),
                      ('etc', tr('💬 기타')),
                    ])
                      ChoiceChip(
                        label: Text(k.$2),
                        selected: kind == k.$1,
                        onSelected: (_) => setLocal(() => kind = k.$1),
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: c,
                  maxLines: 6,
                  maxLength: 3000,
                  decoration: InputDecoration(
                    hintText: tr('어느 화면에서 무엇을 했을 때 어떤 일이 있었는지 적어 주세요.\n예) 애슬릿 모드 > 오늘 운동 > 영상 업로드를 누르면 앱이 멈춰요'),
                  ),
                ),
                Text(tr('앱 버전 {0} · {1}', [AppConfig.version, FeedbackService.platform]),
                    style: TextStyle(
                        color: AppColors.textMuted, fontSize: 12)),
              ],
            ),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: Text(tr('취소'))),
            FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: Text(tr('보내기'))),
          ],
        ),
      ),
    );
    final message = c.text;
    c.dispose();
    if (ok != true) return;
    if (message.trim().isEmpty) {
      if (mounted) showMessage(context, tr('내용을 입력해 주세요.'));
      return;
    }
    try {
      await FeedbackService.send(kind, message);
      if (mounted) showMessage(context, tr('보내 주셔서 감사해요! 빠르게 확인할게요.'));
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e));
    }
  }

  /// 회원 탈퇴
  Future<void> _deleteAccount() async {
    final confirmC = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('회원 탈퇴')),
        content: SizedBox(
          width: 440,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                tr('탈퇴하면 되돌릴 수 없어요.\n\n• 삭제: 내 계정, 내 운동 기록·영상·메모, 내가 보낸 메시지·피드백, 요금제·초대 코드\n• 남는 것: 내가 코치로서 작성해 애슬릿에게 보낸 프로그램 (애슬릿이 계속 볼 수 있어요)\n• 코칭 중인 애슬릿이 있으면 먼저 코칭을 종료해야 해요.'),
              ),
              const SizedBox(height: 16),
              TextField(
                controller: confirmC,
                decoration: InputDecoration(
                  labelText: tr('확인을 위해 "탈퇴"라고 입력해 주세요'),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(tr('취소'))),
          FilledButton(
              style: FilledButton.styleFrom(backgroundColor: AppColors.danger),
              onPressed: () => Navigator.pop(ctx, confirmC.text.trim().toUpperCase() == tr('탈퇴')),
              child: Text(tr('탈퇴하기'))),
        ],
      ),
    );
    confirmC.dispose();
    if (ok != true) {
      if (ok == false && mounted) {
        showMessage(context, tr('탈퇴를 취소했어요.'));
      }
      return;
    }
    try {
      await ProfileService.deleteAccount();
      if (mounted) Navigator.of(context).popUntil((r) => r.isFirst);
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e));
    }
  }

  /// 차단 목록 + 해제
  Future<void> _showBlocked() async {
    List<(String, String)> list;
    try {
      list = await CoachingService.blockedList();
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e));
      return;
    }
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: Text(tr('차단한 사용자')),
          content: SizedBox(
            width: 380,
            child: list.isEmpty
                ? Text(tr('차단한 사용자가 없어요.'))
                : Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (final b in list)
                        FadeIn(child: ListTile(
                          contentPadding: EdgeInsets.zero,
                          leading: NameAvatar(b.$2, radius: 16, userId: b.$1),
                          title: Text(b.$2),
                          trailing: TextButton(
                            onPressed: () async {
                              try {
                                await CoachingService.unblock(b.$1);
                                setLocal(() => list = [
                                      for (final x in list)
                                        if (x.$1 != b.$1) x
                                    ]);
                              } catch (e) {
                                if (ctx.mounted) {
                                  ScaffoldMessenger.of(ctx).showSnackBar(
                                      SnackBar(content: Text(friendlyError(e))));
                                }
                              }
                            },
                            child: Text(tr('차단 해제')),
                          ),
                        )),
                    ],
                  ),
          ),
          actions: [
            FilledButton(
                onPressed: () => Navigator.pop(ctx), child: Text(tr('닫기'))),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final email = Supabase.instance.client.auth.currentUser?.email ?? '';
    return Scaffold(
      appBar: AppBar(
        title: Text(tr('설정')),
        actions: const [ThemeToggle(), LangToggle(), SizedBox(width: 12)],
      ),
      body: _error != null
          ? ErrorRetry(error: _error!, onRetry: _load)
          : _profile == null
              ? const LoadingView()
              : ListView(
                  padding: const EdgeInsets.all(16),
                  children: [
                    MaxWidth(
                      width: 560,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          SectionTitle(tr('내 정보')),
                          DarkCard(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                // 프로필 사진
                                Row(
                                  children: [
                                    NameAvatar(
                                      _profile!.name,
                                      radius: 36,
                                      userId: Supabase.instance.client.auth.currentUser?.id,
                                      url: _profile!.avatarUrl,
                                    ),
                                    const SizedBox(width: 16),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Text(email,
                                              style: TextStyle(
                                                  color: AppColors.textMuted)),
                                          const SizedBox(height: 8),
                                          Wrap(
                                            spacing: 8,
                                            runSpacing: 6,
                                            children: [
                                              OutlinedButton.icon(
                                                onPressed: _changePhoto,
                                                icon: const Icon(Icons.photo_camera_rounded, size: 18),
                                                label: Text(_profile!.avatarUrl == null ? tr('사진 넣기') : tr('사진 바꾸기')),
                                              ),
                                              if (_profile!.avatarUrl != null)
                                                TextButton(
                                                  onPressed: _removePhoto,
                                                  child: Text(tr('사진 삭제'),
                                                      style: TextStyle(color: AppColors.danger)),
                                                ),
                                            ],
                                          ),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 12),
                                TextField(
                                  controller: _nameController,
                                  decoration:
                                      InputDecoration(labelText: tr('이름')),
                                ),
                              ],
                            ),
                          ),
                          DarkCard(
                            onTap: () => Navigator.of(context).push(
                                MaterialPageRoute(
                                    builder: (_) => const MyBodyScreen())),
                            child: Row(
                              children: [
                                Icon(Icons.monitor_weight_rounded,
                                    color: AppColors.neon),
                                SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(tr('내 신체 정보 · 운동 기록'),
                                          style: TextStyle(
                                              fontWeight: FontWeight.w700)),
                                      Text(tr('키·체중·경력·1RM (내 코치만 볼 수 있어요)'),
                                          style: TextStyle(
                                              color: AppColors.textMuted,
                                              fontSize: 12)),
                                    ],
                                  ),
                                ),
                                Icon(Icons.chevron_right,
                                    color: AppColors.textMuted),
                              ],
                            ),
                          ),
                          SectionTitle(tr('운동 설정')),
                          const WorkoutPrefsCard(),
                          SectionTitle(tr('코치 활동')),
                          DarkCard(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                FadeIn(child: SwitchListTile(
                                  contentPadding: EdgeInsets.zero,
                                  title: Text(tr('코치로 활동하기'),
                                      style: TextStyle(
                                          fontWeight: FontWeight.w700)),
                                  subtitle: Text(
                                    tr('켜면 커뮤니티 코치 목록에 표시되고 코칭 신청을 받을 수 있어요.\n끄면 목록에서 사라져요. (이미 코칭 중인 애슬릿은 그대로 유지)'),
                                    style:
                                        TextStyle(color: AppColors.textMuted),
                                  ),
                                  value: _profile!.coachEnabled,
                                  onChanged: (v) => setState(
                                      () => _profile!.coachEnabled = v),
                                )),
                                if (_profile!.coachEnabled) ...[
                                  const SizedBox(height: 8),
                                  TextField(
                                    controller: _bioController,
                                    maxLines: 3,
                                    decoration: InputDecoration(
                                      labelText: tr('코치 소개 (코치 목록에 표시)'),
                                      hintText:
                                          tr('예) 파워리프팅 전문 · 대회 준비 · 초보자 자세 교정'),
                                    ),
                                  ),
                                  const SizedBox(height: 8),
                                  TextField(
                                    controller: _instagramController,
                                    maxLength: 60,
                                    decoration: InputDecoration(
                                      labelText: tr('인스타그램 (선택)'),
                                      hintText: tr('아이디 또는 프로필 링크'),
                                      prefixText: '@ ',
                                      helperText: tr('코치 프로필에 인스타그램 바로가기가 생겨요'),
                                    ),
                                  ),
                                  const SizedBox(height: 14),
                                  Text(tr('전문 분야 (최대 5개 · {0}/5)', [_profile!.coachTags.length]),
                                      style: const TextStyle(
                                          fontWeight: FontWeight.w700)),
                                  const SizedBox(height: 6),
                                  Wrap(
                                    spacing: 6,
                                    runSpacing: 6,
                                    children: [
                                      for (final t in coachTagOptions)
                                        FilterChip(
                                          label: Text(tr(t)),
                                          selected:
                                              _profile!.coachTags.contains(t),
                                          showCheckmark: false,
                                          onSelected: (sel) {
                                            final tags = [
                                              ..._profile!.coachTags
                                            ];
                                            if (sel) {
                                              if (tags.length >= 5) {
                                                showMessage(context,
                                                    tr('전문 분야는 5개까지 고를 수 있어요.'));
                                                return;
                                              }
                                              tags.add(t);
                                            } else {
                                              tags.remove(t);
                                            }
                                            setState(() =>
                                                _profile!.coachTags = tags);
                                          },
                                        ),
                                    ],
                                  ),
                                  const SizedBox(height: 14),
                                  Text(tr('코칭 방식'),
                                      style: TextStyle(
                                          fontWeight: FontWeight.w700)),
                                  const SizedBox(height: 6),
                                  Wrap(
                                    spacing: 6,
                                    children: [
                                      FilterChip(
                                        label: Text(tr('온라인')),
                                        selected: _profile!.coachOnline,
                                        onSelected: (v) => setState(
                                            () => _profile!.coachOnline = v),
                                      ),
                                      FilterChip(
                                        label: Text(tr('오프라인 (대면)')),
                                        selected: _profile!.coachOffline,
                                        onSelected: (v) => setState(
                                            () => _profile!.coachOffline = v),
                                      ),
                                    ],
                                  ),
                                  if (_profile!.coachOffline)
                                    TextField(
                                      controller: _regionController,
                                      maxLength: 40,
                                      decoration: InputDecoration(
                                        labelText: tr('오프라인 지역'),
                                        hintText: tr('예) 서울 강남 / 부산 해운대'),
                                      ),
                                    ),
                                  FadeIn(child: SwitchListTile(
                                    contentPadding: EdgeInsets.zero,
                                    title: Text(tr('문의 메시지 받기')),
                                    subtitle: Text(
                                        tr('끄면 코칭 관계가 없는 사람은 새 메시지를 보낼 수 없어요.'),
                                        style: TextStyle(
                                            color: AppColors.textMuted)),
                                    value: _profile!.acceptInquiries,
                                    onChanged: (v) => setState(
                                        () => _profile!.acceptInquiries = v),
                                  )),
                                  FadeIn(child: SwitchListTile(
                                    contentPadding: EdgeInsets.zero,
                                    title: Text(tr('코칭 인원 공개')),
                                    subtitle: Text(
                                        tr('커뮤니티와 프로필에 "코칭 중 N명"을 보여줘요.'),
                                        style: TextStyle(
                                            color: AppColors.textMuted)),
                                    value: _profile!.showAthleteCount,
                                    onChanged: (v) => setState(
                                        () => _profile!.showAthleteCount = v),
                                  )),
                                  const SizedBox(height: 8),
                                  Wrap(
                                    spacing: 8,
                                    runSpacing: 8,
                                    children: [
                                      OutlinedButton.icon(
                                        onPressed: () => Navigator.of(context)
                                            .push(MaterialPageRoute(
                                                builder: (_) =>
                                                    const CoachPlansScreen())),
                                        icon: const Icon(Icons.sell_rounded),
                                        label: Text(tr('요금제 관리')),
                                      ),
                                      OutlinedButton.icon(
                                        onPressed: () => Navigator.of(context)
                                            .push(MaterialPageRoute(
                                                builder: (_) =>
                                                    const CoachCertsScreen())),
                                        icon: const Icon(Icons.verified_rounded),
                                        label: Text(tr('자격 인증')),
                                      ),
                                      OutlinedButton.icon(
                                        onPressed: () => Navigator.of(context)
                                            .push(MaterialPageRoute(
                                                builder: (_) =>
                                                    const ExerciseLibraryScreen())),
                                        icon: const Icon(Icons.school_rounded),
                                        label: Text(tr('종목 라이브러리')),
                                      ),
                                      OutlinedButton.icon(
                                        onPressed: _showBlocked,
                                        icon: const Icon(Icons.block_rounded),
                                        label: Text(tr('차단한 사용자')),
                                      ),
                                    ],
                                  ),
                                ],
                              ],
                            ),
                          ),
                          const SizedBox(height: 28),
                          NeonButton(
                              text: tr('저장'),
                              onPressed: _save,
                              loading: _saving),
                          if (AppConfig.isBeta) ...[
                            SectionTitle(tr('베타 테스트')),
                            DarkCard(
                              onTap: _sendFeedback,
                              child: Row(
                                children: [
                                  Icon(Icons.campaign_rounded,
                                      color: AppColors.neon),
                                  SizedBox(width: 12),
                                  Expanded(
                                    child: Text(
                                        tr('의견 보내기\n버그나 불편한 점을 알려 주세요.'),
                                        style: TextStyle(height: 1.4)),
                                  ),
                                  Icon(Icons.chevron_right,
                                      color: AppColors.textMuted),
                                ],
                              ),
                            ),
                          ],
                          const SizedBox(height: 24),
                          Center(
                            child: Text(tr('언리미티드 핏 {0}', [AppConfig.version]),
                                style: TextStyle(
                                    color: AppColors.textMuted, fontSize: 12)),
                          ),
                          const SizedBox(height: 8),
                          Center(
                            child: TextButton(
                              onPressed: _deleteAccount,
                              child: Text(tr('회원 탈퇴'),
                                  style: TextStyle(
                                      color: AppColors.textMuted,
                                      decoration: TextDecoration.underline)),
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
