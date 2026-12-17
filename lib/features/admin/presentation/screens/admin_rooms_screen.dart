import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../core/index.dart';
import '../../../../firebase/admin/admin_repository.dart';
import '../../../../models/room_model.dart';
import '../../../../models/user_model.dart';
import '../providers/admin_providers.dart';
import '../widgets/admin_message_dialog.dart';
import '../widgets/admin_scaffold.dart';

class AdminRoomsScreen extends ConsumerStatefulWidget {
  const AdminRoomsScreen({super.key});

  @override
  ConsumerState<AdminRoomsScreen> createState() => _AdminRoomsScreenState();
}

class _AdminRoomsScreenState extends ConsumerState<AdminRoomsScreen> {
  /// Currently applied status filter. `null` means "all statuses".
  RoomStatus? _statusFilter;

  /// The free-text search term. An empty string means "no search".
  String _searchTerm = '';

  final _searchController = TextEditingController();

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  /// Filters the rooms by title, city or owner id.
  ///
  /// The search happens in the app, not in the Firestore query: the admin
  /// list is small and a query per keystroke would need yet another
  /// composite index.
  List<RoomModel> _applySearch(List<RoomModel> rooms) {
    final term = _searchTerm.trim().toLowerCase();
    if (term.isEmpty) return rooms;

    return rooms.where((room) {
      return room.title.toLowerCase().contains(term) ||
          room.location.city.toLowerCase().contains(term) ||
          room.location.state.toLowerCase().contains(term) ||
          room.ownerId.toLowerCase().contains(term);
    }).toList();
  }

  @override
  Widget build(BuildContext context) {
    final roomsAsync = ref.watch(adminRoomsProvider(_statusFilter));

    return AdminScaffold(
      title: 'All Rooms',
      actions: [
        IconButton(
          icon: const Icon(Icons.search),
          tooltip: 'Search rooms',
          // The button used to be an empty `onPressed: () {}` — it looked
          // clickable but did nothing.
          onPressed: () => _showSearch(context),
        ),
      ],
      body: Column(
        children: [
          // The status is picked with a pill which glides to the entry
          // which was chosen — one tap instead of a sheet.
          Padding(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.md,
              AppSpacing.md,
              AppSpacing.md,
              AppSpacing.sm,
            ),
            child: GlidePill<RoomStatus?>(
              selected: _statusFilter,
              height: 36,
              onSelected: (value) => setState(() => _statusFilter = value),
              items: [
                const GlidePillItem<RoomStatus?>(value: null, label: 'All'),
                for (final status in RoomStatus.values)
                  GlidePillItem<RoomStatus?>(
                    value: status,
                    label: status.label,
                  ),
              ],
            ),
          ),
          if (_searchTerm.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.md,
                AppSpacing.sm,
                AppSpacing.md,
                0,
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      'Searching for "$_searchTerm"',
                      style: Theme.of(context).textTheme.bodySmall,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  TextButton(
                    onPressed: () {
                      _searchController.clear();
                      setState(() => _searchTerm = '');
                    },
                    child: const Text('Clear'),
                  ),
                ],
              ),
            ),
          Expanded(
            child: roomsAsync.when(
              data: (rooms) {
                final visible = _applySearch(rooms);
                if (visible.isEmpty) {
                  return Center(
                    child: Padding(
                      padding: const EdgeInsets.all(AppSpacing.md),
                      child: Text(
                        rooms.isEmpty
                            ? 'No rooms found'
                            : 'No rooms match "$_searchTerm"',
                        textAlign: TextAlign.center,
                      ),
                    ),
                  );
                }
                return ListView.builder(
                  padding: const EdgeInsets.all(AppSpacing.md),
                  itemCount: visible.length,
                  itemBuilder: (context, index) => _AdminRoomCard(
                    room: visible[index],
                    onUpdateStatus: (status) async {
                      final error = await ref
                          .read(adminControllerProvider.notifier)
                          .updateRoomStatus(visible[index].roomId, status);
                      if (!context.mounted) return;
                      context.showErrorIfAny(error);
                    },
                    onDelete: () =>
                        _confirmDeleteRoom(context, ref, visible[index]),
                    onMessageOwner: (owner) =>
                        _messageOwner(context, visible[index], owner),
                    // The card itself opens the listing — the card used to
                    // carry an `InkWell` without an `onTap`, so it looked
                    // touchable but did nothing at all.
                    onOpenRoom: () =>
                        context.push('/room/${visible[index].roomId}'),
                  ),
                );
              },
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (error, stack) => Center(child: Text('Error: $error')),
            ),
          ),
        ],
      ),
    );
  }

  /// Opens the search dialog.
  Future<void> _showSearch(BuildContext context) async {
    final controller = TextEditingController(text: _searchTerm);
    final term = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Search rooms'),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(
            hintText: 'Title, city or owner id',
          ),
          onSubmitted: (value) => Navigator.pop(dialogContext, value),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, controller.text),
            child: const Text('Search'),
          ),
        ],
      ),
    );

    // The controller is disposed **after** the dialog has really gone.
    //
    // It used to be disposed right after `showDialog` returned — but the
    // dialog is still on its way out at that moment, and the text field
    // that is still mounted then asks the controller for its value. That
    // throws "A TextEditingController was used after being disposed" and
    // the search dialog crashed on the way out.
    await Future<void>.delayed(const Duration(milliseconds: 300));
    controller.dispose();

    if (!mounted) return;
    _searchController.text = term ?? '';
    setState(() => _searchTerm = term ?? '');
  }

  /// Writes a verified administrator message to the owner of a listing.
  ///
  /// The listing carries the owner id but not the owner profile, so the
  /// profile is read first. The message itself is sent by the server
  /// (`sendAdminMessage`), which owns the conversation and the verified
  /// administrator marker.
  Future<void> _messageOwner(
    BuildContext context,
    RoomModel room,
    UserModel? knownOwner,
  ) async {
    final ownerId = room.ownerId.trim();
    if (ownerId.isEmpty) {
      context.showWarningSnackBar('This listing has no owner to message.');
      return;
    }

    // The card already reads the profile of the owner — it is reused when
    // it is there, so the dialog opens without another wait.
    UserModel? owner = knownOwner;
    if (owner == null) {
      try {
        owner = await ref.read(adminRepositoryProvider).getUser(ownerId);
      } catch (error) {
        if (!context.mounted) return;
        context.showErrorIfAny(readableAuthError(error));
        return;
      }
    }

    if (owner == null) {
      if (!context.mounted) return;
      context.showWarningSnackBar(
        'The profile of the owner of "${room.title}" could not be found.',
      );
      return;
    }

    if (!canReceiveAdminMessage(owner)) {
      if (!context.mounted) return;
      context.showWarningSnackBar(
        '${owner.name} cannot receive administrator messages. The account has '
        'to be active, fully registered and a student or a room owner.',
      );
      return;
    }

    if (!context.mounted) return;
    final result = await AdminMessageDialog.show(context, owner);
    if (result == null || !context.mounted) return;

    await context.push(
      Uri(
        path: '/chat/${result.conversationId}',
        queryParameters: {'peer': result.peerId, 'support': '1'},
      ).toString(),
    );
  }

  void _confirmDeleteRoom(BuildContext context, WidgetRef ref, RoomModel room) {
    final screenContext = context;
    showDialog(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Delete Room'),
        content: Text(
          'Are you sure you want to delete "${room.title}"? Open requests will '
          'be cancelled. A room with an active booking or a pending payment '
          'cannot be deleted.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () async {
              Navigator.pop(dialogContext);
              final error = await ref
                  .read(adminControllerProvider.notifier)
                  .deleteRoom(room.roomId);
              if (!screenContext.mounted) return;
              screenContext.showErrorIfAny(error);
            },
            style: TextButton.styleFrom(foregroundColor: Colors.red),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
  }
}

class _AdminRoomCard extends ConsumerWidget {
  final RoomModel room;
  final ValueChanged<RoomStatus> onUpdateStatus;
  final VoidCallback onDelete;
  final VoidCallback onOpenRoom;

  /// Writes to the owner of the listing.
  ///
  /// The profile of the owner is handed over when the card has it, so the
  /// dialog opens without another read.
  final ValueChanged<UserModel?> onMessageOwner;

  const _AdminRoomCard({
    required this.room,
    required this.onUpdateStatus,
    required this.onDelete,
    required this.onOpenRoom,
    required this.onMessageOwner,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);

    // The listing carries the owner id but not the owner name. The
    // profile is read on its own, so the administrator sees **who** the
    // listing belongs to and can write to that person.
    final ownerAsync = ref.watch(adminUserProvider(room.ownerId));
    final ownerName = ownerAsync.valueOrNull?.name.trim() ?? '';
    final ownerLabel = ownerName.isEmpty
        ? 'Owner: ${room.ownerId}'
        : 'Owner: $ownerName';

    final status = statusColors(context, roomTone(room.status));

    return Card(
      margin: const EdgeInsets.only(bottom: AppSpacing.md),
      child: InkWell(
        onTap: onOpenRoom,
        borderRadius: BorderRadius.circular(AppBorderRadius.lg),
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.md),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 72,
                height: 72,
                decoration: BoxDecoration(
                  color: theme.colorScheme.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(AppBorderRadius.md),
                ),
                child: room.hasImages
                    ? GestureDetector(
                        onTap: () => RoomImageViewer.show(
                          context,
                          imageUrls: room.images,
                        ),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(
                            AppBorderRadius.md,
                          ),
                          child: Image.network(
                            room.primaryImage,
                            fit: BoxFit.cover,
                            width: 72,
                            height: 72,
                          ),
                        ),
                      )
                    : const Icon(Icons.image, size: 28),
              ),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      room.title,
                      style: theme.textTheme.titleMedium,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    Tooltip(
                      message: ownerName.isEmpty
                          ? room.ownerId
                          : '$ownerName (${room.ownerId})',
                      child: Text(
                        ownerLabel,
                        style: theme.textTheme.bodySmall,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    const SizedBox(height: AppSpacing.xs),
                    // The rent and the status are in a `Wrap` and not in a
                    // `Row`: on a narrow phone they did not fit side by
                    // side and the badge ran off the card.
                    Wrap(
                      spacing: AppSpacing.sm,
                      runSpacing: AppSpacing.xs,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          '₹${room.monthlyRent.toInt()}/month',
                          style: theme.textTheme.bodyMedium,
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: AppSpacing.sm,
                            vertical: AppSpacing.xs,
                          ),
                          decoration: BoxDecoration(
                            color: status.container,
                            borderRadius: BorderRadius.circular(
                              AppBorderRadius.full,
                            ),
                          ),
                          child: Text(
                            room.status.label,
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: status.onAccent,
                            ),
                          ),
                        ),
                      ],
                    ),
                    Text(
                      '${room.location.city}, ${room.location.state} • ${room.roomType.label}',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
              // The menu grows out of the button which opened it, so the
              // eye never has to travel to the other corner of the screen.
              OriginAwareMenu(
                semanticLabel: 'Actions for this room',
                triggerBuilder: (onTap) => IconButton(
                  tooltip: 'Actions',
                  icon: const Icon(Icons.more_vert),
                  onPressed: onTap,
                ),
                items: [
                  // The administrator has to be able to write to the owner
                  // of a listing **from the listing itself**. The action is
                  // always offered — a missing menu entry looks exactly
                  // like a missing feature.
                  if (room.ownerId.trim().isNotEmpty)
                    OriginMenuItem(
                      label: 'Message owner',
                      icon: Icons.mail_outline,
                      onTap: () => onMessageOwner(ownerAsync.valueOrNull),
                    ),
                  OriginMenuItem(
                    label: 'Change Status',
                    icon: Icons.swap_horiz,
                    onTap: () => _showStatusDialog(context),
                  ),
                  OriginMenuItem(
                    label: 'Delete Room',
                    icon: Icons.delete_outline,
                    destructive: true,
                    onTap: onDelete,
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _showStatusDialog(BuildContext context) {
    showDialog(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Change Room Status'),
        content: RadioGroup<RoomStatus>(
          groupValue: room.status,
          onChanged: (value) {
            if (value != null) {
              Navigator.pop(dialogContext);
              if (value == RoomStatus.available && room.currentOccupancy > 0) {
                _confirmAvailabilityRelease(context, value);
              } else {
                onUpdateStatus(value);
              }
            }
          },
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: RoomStatus.values
                // A draft is published by the owner through the server. An
                // administrator may delete it, but may not turn it into a
                // published listing.
                .where((status) => status != RoomStatus.draft)
                .map(
                  (status) => RadioListTile<RoomStatus>(
                    title: Text(status.label),
                    value: status,
                  ),
                )
                .toList(),
          ),
        ),
      ),
    );
  }

  Future<void> _confirmAvailabilityRelease(
    BuildContext context,
    RoomStatus status,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Release the joined students?'),
        content: const Text(
          'Making this room available ends every active booking for it and '
          'removes those students immediately. Their other joined rooms are '
          'not affected. Payment and invoice history is kept unchanged.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Keep current bookings'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Make available'),
          ),
        ],
      ),
    );
    if (confirmed == true && context.mounted) onUpdateStatus(status);
  }
}
