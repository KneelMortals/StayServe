import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../models/messaging_model.dart';
import '../../../auth/presentation/providers/auth_provider.dart';
import '../providers/messaging_providers.dart';

/// The entry to the "Messages" section of an area.
///
/// The button shows how many messages are waiting, so the section is
/// reachable from every screen which carries it.
class MessagesButton extends ConsumerWidget {
  /// The route of the section. It is opened with "go", because the section
  /// lives in the shell of the area.
  final String route;

  const MessagesButton({super.key, this.route = '/conversations'});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final conversations =
        ref.watch(conversationsProvider).valueOrNull ??
        const <ConversationModel>[];
    final uid = ref.watch(currentUserProvider)?.uid ?? '';
    final unread = conversations.fold<int>(
      0,
      (sum, conversation) => sum + conversation.getUnreadCountForViewer(uid),
    );

    return IconButton(
      icon: Badge(
        isLabelVisible: unread > 0,
        label: Text(unread > 99 ? '99+' : '$unread'),
        child: const Icon(Icons.chat_bubble_outline),
      ),
      tooltip: 'Messages',
      onPressed: () => context.go(route),
    );
  }
}
