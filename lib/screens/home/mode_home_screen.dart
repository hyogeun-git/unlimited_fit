import 'package:flutter/material.dart';

import '../../i18n/lang_toggle.dart';
import '../../models/user_mode.dart';
import '../../services/notification_service.dart';
import '../../theme/app_colors.dart';
import '../../widgets/video_list.dart';
import '../athlete/athlete_program_tab.dart';
import '../athlete/today_workout_tab.dart';
import '../chat/chat_list_tab.dart';
import '../coach/coach_athletes_tab.dart';
import '../coach/coach_programs_tab.dart';
import '../community/community_tab.dart';
import '../notifications_screen.dart';
import '../settings_screen.dart';
import '../../i18n/i18n.dart';
import '../../theme/theme_toggle.dart';
import '../../widgets/brand_mark.dart';
import '../../widgets/motion.dart';

/// 탭 하나의 정보
class _TabInfo {
  const _TabInfo(this.label, this.icon, this.builder, {this.isChat = false});
  final String label;
  final IconData icon;
  final Widget Function() builder;

  /// 메시지 탭이면 안 읽은 메시지 배지 표시
  final bool isChat;
}

Widget _coachAthletes() => const CoachAthletesTab();
Widget _coachPrograms() => const CoachProgramsTab();
Widget _coachFeedback() => const VideoListView(isCoach: true);
Widget _coachChat() => const ChatListTab(isCoach: true);
Widget _coachCommunity() => const CommunityTab(isCoach: true);
Widget _today() => const TodayWorkoutTab();
Widget _athleteProgram() => const AthleteProgramTab();
Widget _athleteVideos() => const VideoListView(isCoach: false);
Widget _athleteChat() => const ChatListTab(isCoach: false);
Widget _athleteCommunity() => const CommunityTab(isCoach: false);

const _coachTabs = [
  _TabInfo('애슬릿', Icons.groups_rounded, _coachAthletes), // i18n-ignore
  _TabInfo('프로그램', Icons.assignment_rounded, _coachPrograms), // i18n-ignore
  _TabInfo('피드백', Icons.video_library_rounded, _coachFeedback), // i18n-ignore
  _TabInfo('메시지', Icons.chat_bubble_rounded, _coachChat, isChat: true), // i18n-ignore
  _TabInfo('커뮤니티', Icons.public_rounded, _coachCommunity), // i18n-ignore
];

const _athleteTabs = [
  _TabInfo('오늘 운동', Icons.fitness_center_rounded, _today), // i18n-ignore
  _TabInfo('프로그램', Icons.assignment_rounded, _athleteProgram), // i18n-ignore
  _TabInfo('내 영상', Icons.videocam_rounded, _athleteVideos), // i18n-ignore
  _TabInfo('메시지', Icons.chat_bubble_rounded, _athleteChat, isChat: true), // i18n-ignore
  _TabInfo('커뮤니티', Icons.public_rounded, _athleteCommunity), // i18n-ignore
];

class ModeHomeScreen extends StatefulWidget {
  const ModeHomeScreen({
    super.key,
    required this.mode,
    required this.name,
    required this.onSwitchMode,
    required this.onSignOut,
    required this.onProfileChanged,
    required this.onGoTo,
    this.initialTab = 0,
  });

  final UserMode mode;
  final String name;
  final VoidCallback onSwitchMode;
  final VoidCallback onSignOut;
  final VoidCallback onProfileChanged;

  /// 다른 모드의 탭으로 이동 (알림에서)
  final void Function(UserMode mode, int tab) onGoTo;
  final int initialTab;

  @override
  State<ModeHomeScreen> createState() => _ModeHomeScreenState();
}

class _ModeHomeScreenState extends State<ModeHomeScreen> {
  late int _index = widget.initialTab.clamp(0, 4);

  // 탭을 다시 누르면 새로 불러오도록 탭마다 키를 둠
  final Map<int, int> _tabVersion = {};

  Future<void> _openNotifications() async {
    final target = await Navigator.of(context).push<NotificationTarget>(
      MaterialPageRoute(builder: (_) => NotificationsScreen(mode: widget.mode)),
    );
    Badges.refresh();
    if (target == null || !mounted) return;
    if (target.mode == widget.mode) {
      setState(() {
        _index = target.tab;
        _tabVersion[target.tab] = (_tabVersion[target.tab] ?? 0) + 1;
      });
    } else {
      widget.onGoTo(target.mode, target.tab);
    }
  }

  Future<void> _openSettings() async {
    final changed = await Navigator.of(context).push<bool>(
      MaterialPageRoute(builder: (_) => const SettingsScreen()),
    );
    if (changed == true) widget.onProfileChanged();
  }

  void _selectTab(int i) {
    setState(() {
      if (i == _index) {
        _tabVersion[i] = (_tabVersion[i] ?? 0) + 1; // 같은 탭 → 새로고침
      }
      _index = i;
    });
    Badges.refresh();
  }

  Widget _countBadge(int count, Widget child) => Badge(
        isLabelVisible: count > 0,
        label: Text(count > 99 ? '99+' : '$count'),
        backgroundColor: AppColors.danger,
        child: child,
      );

  @override
  Widget build(BuildContext context) {
    final isCoach = widget.mode == UserMode.coach;
    final tabs = isCoach ? _coachTabs : _athleteTabs;
    final other = isCoach ? UserMode.athlete : UserMode.coach;
    final tab = tabs[_index];
    // 휴대폰처럼 좁은 화면이면 상단 버튼을 줄임
    final narrow = MediaQuery.sizeOf(context).width < 520;

    return ValueListenableBuilder<BadgeCounts>(
      valueListenable: Badges.counts,
      builder: (context, badges, _) {
        final myNotif =
            isCoach ? badges.coachNotifications : badges.athleteNotifications;
        final otherNotif =
            isCoach ? badges.athleteNotifications : badges.coachNotifications;
        return Scaffold(
          appBar: AppBar(
            titleSpacing: 16,
            title: Row(
              children: [
                const BrandMark(size: 30),
                const SizedBox(width: 8),
                Flexible(
                  child: Text.rich(
                    TextSpan(children: [
                      TextSpan(text: 'UNLIMITED '),
                      TextSpan(text: 'FIT', style: TextStyle(color: AppColors.neon)),
                    ]),
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.w900, letterSpacing: 1),
                  ),
                ),
                const SizedBox(width: 10),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: AppColors.neon,
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Text(
                    widget.mode.label,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w800,
                      color: AppColors.white,
                    ),
                  ),
                ),
              ],
            ),
            actions: [
              // 언어 전환 (KOR / ENG)
              const Center(child: LangToggle()),
              const ThemeToggle(), // 다크 / 라이트
              // 다른 모드에 안 읽은 알림이 있으면 점 표시
              _countBadge(
                otherNotif,
                narrow
                    ? IconButton(
                        tooltip: tr('{0} 모드', [other.korean]),
                        onPressed: widget.onSwitchMode,
                        icon: Icon(Icons.swap_horiz_rounded,
                            color: AppColors.neon),
                      )
                    : TextButton.icon(
                        onPressed: widget.onSwitchMode,
                        icon: Icon(Icons.swap_horiz_rounded,
                            color: AppColors.neon),
                        label: Text(
                          tr('{0} 모드', [other.korean]),
                          style: TextStyle(color: AppColors.neon),
                        ),
                      ),
              ),
              IconButton(
                tooltip: tr('알림'),
                onPressed: _openNotifications,
                icon: _countBadge(
                    myNotif, const Icon(Icons.notifications_rounded)),
              ),
              // 좁은 화면: 설정 · 로그아웃은 ⋮ 메뉴로
              if (narrow)
                PopupMenuButton<int>(
                  tooltip: tr('더보기'),
                  icon: const Icon(Icons.more_vert_rounded),
                  onSelected: (v) {
                    if (v == 0) _openSettings();
                    if (v == 1) widget.onSignOut();
                  },
                  itemBuilder: (_) => [
                    PopupMenuItem(
                      value: 0,
                      child: FadeIn(child: ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(Icons.settings_rounded),
                        title: Text(tr('설정')),
                      )),
                    ),
                    PopupMenuItem(
                      value: 1,
                      child: FadeIn(child: ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(Icons.logout_rounded),
                        title: Text(tr('로그아웃')),
                      )),
                    ),
                  ],
                )
              else ...[
                IconButton(
                  tooltip: tr('설정'),
                  onPressed: _openSettings,
                  icon: const Icon(Icons.settings_rounded),
                ),
                IconButton(
                  tooltip: tr('로그아웃'),
                  onPressed: widget.onSignOut,
                  icon: const Icon(Icons.logout_rounded),
                ),
              ],
              const SizedBox(width: 4),
            ],
          ),
          body: SafeArea(
            // 탭 전환: 방향에 맞춰 스르륵
            child: TabSwitcher(
              index: _index,
              child: KeyedSubtree(
                key: ValueKey('${tab.label}-${_tabVersion[_index] ?? 0}'),
                child: tab.builder(),
              ),
            ),
          ),
          bottomNavigationBar: NavComet(
            index: _index,
            count: tabs.length,
            child: NavigationBar(
            animationDuration: Motion.slow,
            selectedIndex: _index,
            onDestinationSelected: _selectTab,
            destinations: [
              for (final t in tabs)
                NavigationDestination(
                  icon: _countBadge(t.isChat ? badges.unreadMessages : 0,
                      Icon(t.icon, color: AppColors.textMuted)),
                  selectedIcon: _countBadge(t.isChat ? badges.unreadMessages : 0,
                      Icon(t.icon, color: AppColors.neon)),
                  label: tr(t.label),
                ),
            ],
          ),
          ),
        );
      },
    );
  }
}
