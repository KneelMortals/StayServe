import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../core/index.dart';
import '../../../../firebase/messaging/conversation_repository.dart';
import '../../../../models/messaging_model.dart';
import '../../../auth/presentation/providers/auth_provider.dart';
import '../../../messaging/presentation/providers/messaging_providers.dart';

/// The messageable "Help & Support" screen of a student or a room owner.
///
/// The screen writes to the StayServe support team. It never shows an
/// email address: the support team answers inside the app, in the same
/// thread which holds the question.
class HelpSupportScreen extends ConsumerWidget {
  const HelpSupportScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final conversationsAsync = ref.watch(conversationsProvider);
    final currentUid = ref.watch(currentUserProvider)?.uid ?? '';

    // Only the support threads belong to this screen. The chats with the
    // owners and the students live in the "Messages" section.
    final supportThreads = (conversationsAsync.valueOrNull ?? const [])
        .where((conversation) => conversation.isAdminSupport)
        .toList();

    return Scaffold(
      appBar: AppBar(
        title: const Text('Help & Support'),
        // The screen is opened from the profile with `context.go(...)`,
        // which replaces the navigation stack — without this button there
        // was no way out of the screen on an iPhone.
        leading: const PreviousPageButton(),
      ),
      body: ListView(
        padding: const EdgeInsets.all(AppSpacing.md),
        children: [
          Card(
            margin: EdgeInsets.zero,
            child: Padding(
              padding: const EdgeInsets.all(AppSpacing.md),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Write to the StayServe team',
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: AppSpacing.xs),
                  Text(
                    'Your message goes straight to the support team, and the '
                    'answer arrives in the same thread. We usually reply '
                    'within one working day.',
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: AppSpacing.md),
                  AppButton(
                    label: 'Write to the support team',
                    icon: const Icon(Icons.edit_outlined, size: 18),
                    onPressed: () => _openComposer(context, ref),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: AppSpacing.lg),
          Text(
            'Your support messages',
            style: Theme.of(
              context,
            ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: AppSpacing.sm),
          if (conversationsAsync.isLoading && supportThreads.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: AppSpacing.lg),
              child: Center(child: CircularProgressIndicator()),
            )
          else if (supportThreads.isEmpty)
            Card(
              margin: EdgeInsets.zero,
              child: Padding(
                padding: const EdgeInsets.all(AppSpacing.md),
                child: Row(
                  children: [
                    Icon(
                      Icons.support_agent,
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                    const SizedBox(width: AppSpacing.md),
                    const Expanded(
                      child: Text(
                        'No support message yet. Write to us and we will '
                        'answer here.',
                      ),
                    ),
                  ],
                ),
              ),
            )
          else
            ...supportThreads.map(
              (conversation) => _SupportThreadTile(
                conversation: conversation,
                unread: conversation.getUnreadCountForViewer(currentUid) > 0,
                onTap: () => context.push(
                  Uri(
                    path: '/chat/${conversation.conversationId}',
                    queryParameters: {'peer': adminSupportIdentity},
                  ).toString(),
                ),
              ),
            ),
        ],
      ),
    );
  }

  /// Opens the form in which the message is written.
  Future<void> _openComposer(BuildContext context, WidgetRef ref) async {
    final conversationId = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (sheetContext) => const _SupportComposer(),
    );
    if (conversationId == null || conversationId.isEmpty) return;
    if (!context.mounted) return;
    context.push(
      Uri(
        path: '/chat/$conversationId',
        queryParameters: {'peer': adminSupportIdentity},
      ).toString(),
    );
  }
}

/// One support thread of the account.
class _SupportThreadTile extends StatelessWidget {
  final ConversationModel conversation;
  final bool unread;
  final VoidCallback onTap;

  const _SupportThreadTile({
    required this.conversation,
    required this.unread,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final title = conversation.subject.isNotEmpty
        ? conversation.subject
        : 'StayServe Support';

    return Card(
      margin: const EdgeInsets.only(bottom: AppSpacing.sm),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppBorderRadius.lg),
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.md),
          child: Row(
            children: [
              Stack(
                children: [
                  AppAvatar(name: 'StayServe Admin', radius: 24),
                  if (unread)
                    Positioned(
                      right: 0,
                      top: 0,
                      child: Container(
                        width: 12,
                        height: 12,
                        decoration: BoxDecoration(
                          color: theme.colorScheme.primary,
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: theme.colorScheme.surface,
                            width: 2,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: unread ? FontWeight.w700 : FontWeight.w500,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 2),
                    Text(
                      conversation.lastMessage.isEmpty
                          ? 'No messages yet'
                          : conversation.lastMessage,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              Text(
                AppFormatters.formatRelativeTime(conversation.lastMessageAt),
                style: theme.textTheme.labelSmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The form in which the question is written.
///
/// The sheet returns the id of the thread, so the screen can open the chat
/// right after the message was stored.
class _SupportComposer extends ConsumerStatefulWidget {
  const _SupportComposer();

  @override
  ConsumerState<_SupportComposer> createState() => _SupportComposerState();
}

class _SupportComposerState extends ConsumerState<_SupportComposer> {
  final _subjectController = TextEditingController();
  final _messageController = TextEditingController();
  bool _sending = false;
  String? _error;

  @override
  void dispose() {
    _subjectController.dispose();
    _messageController.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final message = _messageController.text.trim();
    if (message.isEmpty) {
      setState(() => _error = 'Enter a message');
      return;
    }
    if (_sending) return;

    setState(() {
      _sending = true;
      _error = null;
    });

    try {
      final repository = ref.read(conversationRepositoryProvider);
      final result = await repository.startSupportConversation(
        content: message,
        subject: _subjectController.text.trim(),
      );
      if (!mounted) return;
      Navigator.of(context).pop(result.conversationId);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _sending = false;
        _error = error.toString().replaceFirst('Exception: ', '');
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      // The keyboard covers the lower half of the screen. The sheet moves
      // up with it, so the field and the button stay visible.
      padding: EdgeInsets.only(
        bottom: MediaQuery.of(context).viewInsets.bottom,
      ),
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(AppSpacing.md),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Write to the support team',
              style: theme.textTheme.titleLarge?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: AppSpacing.sm),
            Text(
              'Tell us what happened. The support team answers in this thread.',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: AppSpacing.md),
            AppTextField(
              label: 'Subject (optional)',
              hint: 'What is it about?',
              controller: _subjectController,
              maxLength: 120,
              textInputAction: TextInputAction.next,
            ),
            const SizedBox(height: AppSpacing.sm),
            AppTextField(
              label: 'Your message',
              hint: 'Describe your problem',
              controller: _messageController,
              maxLines: 5,
              maxLength: 1000,
              keyboardType: TextInputType.multiline,
              textInputAction: TextInputAction.newline,
            ),
            if (_error != null) ...[
              const SizedBox(height: AppSpacing.sm),
              Text(
                _error!,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.error,
                ),
              ),
            ],
            const SizedBox(height: AppSpacing.md),
            AppButton(
              label: 'Send message',
              isLoading: _sending,
              onPressed: _sending ? null : _send,
            ),
            const SizedBox(height: AppSpacing.sm),
            AppButton(
              label: 'Cancel',
              type: ButtonType.text,
              onPressed: _sending ? null : () => Navigator.of(context).pop(),
            ),
          ],
        ),
      ),
    );
  }
}
