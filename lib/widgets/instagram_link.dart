import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../theme/app_colors.dart';
import 'neon_widgets.dart';
import '../i18n/i18n.dart';

/// 인스타그램 열기 (앱이 있으면 앱, 없으면 브라우저)
Future<void> openInstagram(BuildContext context, String handle) async {
  final uri = Uri.parse('https://www.instagram.com/$handle/');
  final ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
  if (!ok && context.mounted) showMessage(context, tr('인스타그램을 열 수 없어요.'));
}

/// 코치 카드용 작은 링크: "📷 @handle"
class InstagramChip extends StatelessWidget {
  const InstagramChip(this.handle, {super.key});
  final String handle;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: () => openInstagram(context, handle),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.camera_alt_outlined, size: 15, color: AppColors.neon),
            const SizedBox(width: 4),
            Flexible(
              child: Text('@$handle',
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                      color: AppColors.neon, fontSize: 13, fontWeight: FontWeight.w600)),
            ),
          ],
        ),
      ),
    );
  }
}

/// 코치 프로필용 큰 버튼
class InstagramButton extends StatelessWidget {
  const InstagramButton(this.handle, {super.key});
  final String handle;

  @override
  Widget build(BuildContext context) {
    return OutlinedButton.icon(
      onPressed: () => openInstagram(context, handle),
      icon: const Icon(Icons.camera_alt_outlined, size: 18),
      label: Text(tr('인스타그램 @{0}', [handle])),
    );
  }
}
