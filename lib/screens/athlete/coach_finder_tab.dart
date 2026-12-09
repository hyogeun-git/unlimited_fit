import 'package:flutter/material.dart';

import '../community/community_tab.dart';

/// (예전 이름 호환용) 애슬릿 커뮤니티 탭 → CommunityTab 사용
class CoachFinderTab extends StatelessWidget {
  const CoachFinderTab({super.key});

  @override
  Widget build(BuildContext context) => const CommunityTab(isCoach: false);
}
