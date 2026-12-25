import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:firebase_auth/firebase_auth.dart';

import '../../../../core/index.dart';
import '../../../../../firebase/index.dart';
import '../../../../../models/interaction_model.dart';
import '../../../../../models/join_request_model.dart';
import '../../../../../models/room_model.dart';
import '../../../../../services/user_location_provider.dart';
import '../../../messaging/presentation/providers/messaging_providers.dart';
import '../../../messaging/presentation/widgets/interaction_status_notice.dart';
import '../../../reviews/presentation/providers/review_providers.dart';
import '../../../reviews/presentation/screens/room_reviews_screen.dart';
import '../providers/student_providers.dart';
import '../widgets/room_visit_sheet.dart';

class RoomDetailScreen extends ConsumerWidget {
  final String roomId;
  const RoomDetailScreen({required this.roomId, super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final roomAsync = ref.watch(roomProvider(roomId));

    return Scaffold(
      body: roomAsync.when(
        data: (room) {
          if (room == null) {
            return const Center(child: Text('Room not found'));
          }
          return _RoomDetailContent(room: room);
        },
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, st) => Center(child: Text('Error: $e')),
      ),
    );
  }
}

class _RoomDetailContent extends ConsumerStatefulWidget {
  final RoomModel room;
  const _RoomDetailContent({required this.room});

  @override
  ConsumerState<_RoomDetailContent> createState() => _RoomDetailContentState();
}

class _RoomDetailContentState extends ConsumerState<_RoomDetailContent> {
  bool _isSaved = false;

  /// The gallery of the room photos.
  ///
  /// The listing may contain up to [AppConstants.maxImagesPerRoom] photos.
  /// A single hero image used to be rendered here, which made every photo
  /// except the first one invisible to students. The page view now shows
  /// every uploaded photo and the thumbnail strip below it makes all of
  /// them directly reachable.
  final PageController _imagePageController = PageController();
  int _currentImageIndex = 0;

  /// The request that was sent from this screen.
  ///
  /// The stream of the requests needs a moment to deliver the new request.
  /// The room and the id of the request are remembered here so the request
  /// state can be shown **right away**.
  String? _requestSentForRoomId;
  String? _requestSentRequestId;

  /// A request is being sent or cancelled — the buttons are locked while
  /// it runs, so a second tap cannot start a second request.
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _loadSavedState();
  }

  @override
  void didUpdateWidget(covariant _RoomDetailContent oldWidget) {
    super.didUpdateWidget(oldWidget);

    // The owner may add or remove photos while the student is looking at
    // the listing. Keep the gallery on a valid image after that update.
    if (widget.room.images.isEmpty) {
      _currentImageIndex = 0;
      return;
    }
    if (_currentImageIndex >= widget.room.images.length) {
      _currentImageIndex = 0;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _imagePageController.hasClients) {
          _imagePageController.jumpToPage(0);
        }
      });
    }
  }

  @override
  void dispose() {
    _imagePageController.dispose();
    super.dispose();
  }

  Future<void> _loadSavedState() async {
    try {
      final saved = await ref
          .read(studentRepositoryProvider)
          .isRoomSaved(widget.room.roomId);
      if (mounted) setState(() => _isSaved = saved);
    } catch (_) {
      // Not being able to read the saved state must not block the screen.
    }
  }

  Future<void> _toggleSaved() async {
    final previous = _isSaved;
    setState(() => _isSaved = !previous);

    try {
      await ref
          .read(studentRepositoryProvider)
          .toggleSavedRoom(widget.room.roomId);
      // The widget may have been closed while the write was in flight.
      if (!mounted) return;
      ref.invalidate(savedRoomsProvider);
    } catch (e) {
      if (!mounted) return;
      // Roll back the optimistic update.
      setState(() => _isSaved = previous);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(readableAuthError(e)),
          backgroundColor: Theme.of(context).colorScheme.error,
        ),
      );
    }
  }

  /// The request of the current student for [roomId] that is still alive.
  ///
  /// A **cancelled** or **rejected** request is over — the student may ask
  /// for the room again, so it does not count.
  JoinRequestModel? _activeRequestFor(
    List<JoinRequestModel> requests,
    String roomId,
  ) {
    // The list comes from Firestore sorted by date, newest first — the
    // first match is the one that counts.
    for (final request in requests) {
      if (request.roomId != roomId) continue;
      if (request.isClosed) continue;
      return request;
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final room = widget.room;
    final isAvailable = room.isAvailable;
    final currentUser = ref.watch(currentUserProvider);
    final currentUserRole = ref.watch(currentUserRoleProvider);
    final contactAsync =
        currentUser != null &&
            currentUserRole == UserRole.student &&
            room.ownerId != currentUser.uid
        ? ref.watch(roomContactDetailsProvider(room.roomId))
        : null;
    final location = ref.watch(userLocationProvider);
    final distanceKm = roomDistanceFromUser(room, location);

    // -------------------------------------------------------------------
    // The owner may have accepted the request of this student.
    //
    // That is the moment the student gets the location of the room: before
    // it they only see the rough area (the city), after it they can see
    // where the room is and how to get there.
    // -------------------------------------------------------------------
    final requests =
        ref.watch(myJoinRequestsProvider).valueOrNull ??
        const <JoinRequestModel>[];
    final isAccepted = ownerAcceptedRequestFor(requests, room.roomId);

    // -------------------------------------------------------------------
    // The request of this student for this room.
    //
    // As long as it exists, the room does not offer a second booking
    // request. A student may withdraw it only before the booking is
    // activated; afterwards the room shows that the student has joined.
    // -------------------------------------------------------------------
    final activeRequest = _activeRequestFor(requests, room.roomId);
    final sentRequestWasClosed =
        _requestSentRequestId != null &&
        requests.any(
          (request) =>
              request.requestId == _requestSentRequestId && request.isClosed,
        );

    return Scaffold(
      body: CustomScrollView(
        slivers: [
          _buildAppBar(context, room),
          if (room.images.length > 1)
            SliverToBoxAdapter(child: _buildImageThumbnails(context, room)),
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.all(AppSpacing.md),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _buildRoomInfo(context, room, distanceKm, isAccepted),
                  const SizedBox(height: AppSpacing.lg),
                  _buildReviews(context, room),
                  const SizedBox(height: AppSpacing.lg),
                  _buildAmenities(context, room),
                  const SizedBox(height: AppSpacing.lg),
                  _buildOwnerInfo(context, room, contactAsync),
                  const SizedBox(height: AppSpacing.lg),
                  if (contactAsync?.hasError == true) ...[
                    InteractionStatusNotice(
                      isLoading: false,
                      onRetry: () => ref.invalidate(
                        roomContactDetailsProvider(room.roomId),
                      ),
                    ),
                    const SizedBox(height: AppSpacing.md),
                  ],
                  _buildActionButtons(
                    context,
                    room,
                    currentUser,
                    currentUserRole,
                    contactAsync,
                    isAvailable,
                    isAccepted,
                    activeRequest,
                    sentRequestWasClosed,
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildAppBar(BuildContext context, RoomModel room) {
    return SliverAppBar(
      expandedHeight: 300,
      pinned: true,
      actions: [
        // The heart fills with a liquid when the room is saved — the
        // water is the sign that the room is kept.
        Padding(
          padding: const EdgeInsets.only(right: AppSpacing.md),
          child: LiquidHeart(
            filled: _isSaved,
            size: 26,
            semanticLabel: _isSaved ? 'Remove from saved' : 'Save room',
            onChanged: (_) => _toggleSaved(),
          ),
        ),
      ],
      flexibleSpace: FlexibleSpaceBar(
        background: _buildImageGallery(context, room),
      ),
    );
  }

  /// Opens one room photo and keeps the detail gallery on the same image.
  Future<void> _openRoomImage(
    BuildContext context,
    RoomModel room,
    int index,
  ) async {
    if (room.images.isEmpty) return;
    final safeIndex = index.clamp(0, room.images.length - 1).toInt();
    if (_currentImageIndex != safeIndex) {
      setState(() => _currentImageIndex = safeIndex);
    }
    if (_imagePageController.hasClients) {
      _imagePageController.jumpToPage(safeIndex);
    } else {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _imagePageController.hasClients) {
          _imagePageController.jumpToPage(safeIndex);
        }
      });
    }
    await RoomImageViewer.show(
      context,
      imageUrls: room.images,
      initialIndex: safeIndex,
    );
  }

  /// The large, swipeable gallery of every photo uploaded for the room.
  Widget _buildImageGallery(BuildContext context, RoomModel room) {
    if (!room.hasImages) {
      return Container(
        color: Theme.of(context).colorScheme.surfaceContainerHighest,
        child: const Center(child: Icon(Icons.image, size: 80)),
      );
    }

    final safeIndex = _currentImageIndex.clamp(0, room.images.length - 1);

    return Stack(
      fit: StackFit.expand,
      children: [
        PageView.builder(
          controller: _imagePageController,
          itemCount: room.images.length,
          onPageChanged: (index) {
            if (!mounted) return;
            setState(() => _currentImageIndex = index);
          },
          itemBuilder: (context, index) {
            return AppImage(
              key: ValueKey('room-gallery-image-${room.images[index]}'),
              imageUrl: room.images[index],
              fit: BoxFit.cover,
              onTap: () => _openRoomImage(context, room, index),
              placeholder: Container(
                color: Theme.of(context).colorScheme.surfaceContainerHighest,
                child: const Center(child: CircularProgressIndicator()),
              ),
              errorWidget: Container(
                color: Theme.of(context).colorScheme.surfaceContainerHighest,
                child: const Center(
                  child: Icon(Icons.image_not_supported, size: 64),
                ),
              ),
            );
          },
        ),
        if (room.images.length > 1)
          Positioned(
            right: AppSpacing.md,
            bottom: AppSpacing.md,
            child: Container(
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.sm,
                vertical: AppSpacing.xs,
              ),
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: 0.65),
                borderRadius: BorderRadius.circular(AppBorderRadius.full),
              ),
              child: Text(
                '${safeIndex + 1} / ${room.images.length}',
                style: Theme.of(context).textTheme.labelMedium?.copyWith(
                  color: Colors.white,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ),
      ],
    );
  }

  /// A strip with one thumbnail for every uploaded photo.
  ///
  /// It makes the complete set of photos visible at a glance instead of
  /// hiding the additional photos behind an undiscoverable gesture.
  Widget _buildImageThumbnails(BuildContext context, RoomModel room) {
    final theme = Theme.of(context);
    final selectedIndex = _currentImageIndex.clamp(0, room.images.length - 1);

    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.md,
        AppSpacing.sm,
        AppSpacing.md,
        0,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text('Photos', style: theme.textTheme.titleMedium),
              const Spacer(),
              Text(
                '${selectedIndex + 1} of ${room.images.length}',
                style: theme.textTheme.labelMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),
          SizedBox(
            height: 68,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: room.images.length,
              separatorBuilder: (_, __) => const SizedBox(width: AppSpacing.sm),
              itemBuilder: (context, index) {
                final selected = index == selectedIndex;
                return Semantics(
                  button: true,
                  selected: selected,
                  label: 'Room photo ${index + 1} of ${room.images.length}',
                  child: InkWell(
                    key: ValueKey(
                      'room-gallery-thumbnail-${room.images[index]}',
                    ),
                    onTap: () => _openRoomImage(context, room, index),
                    borderRadius: BorderRadius.circular(AppBorderRadius.sm),
                    child: Container(
                      width: 84,
                      padding: EdgeInsets.all(selected ? 2 : 0),
                      decoration: BoxDecoration(
                        border: selected
                            ? Border.all(
                                color: theme.colorScheme.primary,
                                width: 2,
                              )
                            : null,
                        borderRadius: BorderRadius.circular(AppBorderRadius.sm),
                      ),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(AppBorderRadius.xs),
                        child: AppImage(
                          imageUrl: room.images[index],
                          fit: BoxFit.cover,
                          placeholder: Container(
                            color: theme.colorScheme.surfaceContainerHighest,
                            child: const Icon(Icons.image_outlined),
                          ),
                          errorWidget: Container(
                            color: theme.colorScheme.surfaceContainerHighest,
                            child: const Icon(Icons.image_not_supported),
                          ),
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildRoomInfo(
    BuildContext context,
    RoomModel room,
    double? distanceKm,
    bool isAccepted,
  ) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(room.title, style: theme.textTheme.headlineSmall),
        const SizedBox(height: AppSpacing.sm),
        Row(
          children: [
            Icon(
              Icons.location_on,
              size: 16,
              color: theme.colorScheme.onSurfaceVariant,
            ),
            const SizedBox(width: AppSpacing.xs),
            Expanded(
              child: Text(
                room.location.shortAddress,
                style: theme.textTheme.bodyMedium,
              ),
            ),
            if (distanceKm != null) ...[
              const SizedBox(width: AppSpacing.sm),
              Icon(
                Icons.near_me_outlined,
                size: 16,
                color: theme.colorScheme.primary,
              ),
              const SizedBox(width: AppSpacing.xs),
              Text(
                DistanceUtils.formatDistance(distanceKm),
                style: theme.textTheme.labelMedium?.copyWith(
                  color: theme.colorScheme.primary,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ],
        ),
        // -------------------------------------------------------------------
        // The full address is only shown once the owner accepted the request.
        //
        // Before that the student only gets the rough area — the address is
        // what the student needs to actually **visit** the room, and that is
        // only fair once the owner agreed to the booking.
        // -------------------------------------------------------------------
        if (isAccepted) ...[
          const SizedBox(height: AppSpacing.xs),
          Text(
            'The exact address is available from Visit details.',
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
              fontStyle: FontStyle.italic,
            ),
          ),
        ] else ...[
          const SizedBox(height: AppSpacing.xs),
          Text(
            'The exact address is shown once the owner accepts your request.',
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
              fontStyle: FontStyle.italic,
            ),
          ),
        ],
        const SizedBox(height: AppSpacing.md),
        Row(
          children: [
            Text(
              AppFormatters.formatCurrency(room.monthlyRent),
              style: theme.textTheme.headlineMedium?.copyWith(
                color: theme.colorScheme.primary,
              ),
            ),
            const SizedBox(width: AppSpacing.md),
            Text(
              'Deposit: ${AppFormatters.formatCurrency(room.securityDeposit)}',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.lg),
        Text('Description', style: theme.textTheme.titleLarge),
        const SizedBox(height: AppSpacing.sm),
        Text(room.description, style: theme.textTheme.bodyMedium),
        const SizedBox(height: AppSpacing.lg),
        Wrap(
          spacing: AppSpacing.sm,
          runSpacing: AppSpacing.sm,
          children: [
            _InfoChip(label: room.roomType.label, icon: Icons.person),
            _InfoChip(label: room.furnishing.label, icon: Icons.chair),
            _InfoChip(
              label: 'Available from ${_formatDate(room.availableFrom)}',
              icon: Icons.calendar_today,
            ),
            _InfoChip(
              label: room.genderPreference.label,
              icon: room.genderPreference == GenderPreference.male
                  ? Icons.male
                  : room.genderPreference == GenderPreference.female
                  ? Icons.female
                  : Icons.transgender,
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.md),
        Row(
          children: [
            Text(
              '${room.availableSlots} / ${room.occupancy} slots available',
              style: theme.textTheme.bodyMedium,
            ),
            const Spacer(),
            Container(
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.sm,
                vertical: AppSpacing.xs,
              ),
              decoration: BoxDecoration(
                color: room.status == RoomStatus.available
                    ? Colors.green.withValues(alpha: 0.1)
                    : Colors.orange.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(AppBorderRadius.full),
              ),
              child: Text(
                room.status.label,
                style: theme.textTheme.labelSmall?.copyWith(
                  color: room.status == RoomStatus.available
                      ? Colors.green
                      : Colors.orange,
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }

  /// The reviews of the room — and the way into them.
  Widget _buildReviews(BuildContext context, RoomModel room) {
    final theme = Theme.of(context);
    final summary = ref.watch(roomReviewSummaryProvider(room.roomId));

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Text('Reviews', style: theme.textTheme.titleLarge),
            const SizedBox(width: AppSpacing.sm),
            if (summary.count > 0)
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.star, size: 16, color: Colors.amber),
                  const SizedBox(width: 2),
                  Text(
                    '${summary.averageLabel} (${summary.count})',
                    style: theme.textTheme.bodyMedium,
                  ),
                ],
              ),
          ],
        ),
        const SizedBox(height: AppSpacing.sm),
        InkWell(
          onTap: () => openRoomReviews(context, room.roomId),
          borderRadius: BorderRadius.circular(AppBorderRadius.md),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
            child: Row(
              children: [
                Icon(
                  Icons.reviews_outlined,
                  size: 18,
                  color: theme.colorScheme.onSurfaceVariant,
                ),
                const SizedBox(width: AppSpacing.sm),
                Expanded(
                  child: Text(
                    summary.count == 0
                        ? 'No reviews yet — be the first one'
                        : 'Read all ${summary.count} review'
                              '${summary.count == 1 ? '' : 's'}',
                    style: theme.textTheme.bodyMedium,
                  ),
                ),
                Icon(
                  Icons.chevron_right,
                  size: 18,
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildAmenities(BuildContext context, RoomModel room) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Amenities', style: theme.textTheme.titleLarge),
        const SizedBox(height: AppSpacing.md),
        Wrap(
          spacing: AppSpacing.sm,
          runSpacing: AppSpacing.sm,
          children: room.amenities
              .map(
                (a) => Chip(
                  label: Text(a),
                  avatar: Icon(
                    Icons.check_circle,
                    size: 16,
                    color: theme.colorScheme.primary,
                  ),
                ),
              )
              .toList(),
        ),
      ],
    );
  }

  Widget _buildOwnerInfo(
    BuildContext context,
    RoomModel room,
    AsyncValue<RoomContactDetails>? contactAsync,
  ) {
    final theme = Theme.of(context);
    final currentUser = ref.watch(currentUserProvider);
    final isOwnRoom = currentUser != null && room.ownerId == currentUser.uid;
    final contact = contactAsync?.valueOrNull;
    final ownerName = contact?.ownerName.trim().isNotEmpty == true
        ? contact!.ownerName.trim()
        : room.ownerId;
    final contactBlocked = contact?.isBlocked ?? false;
    final interactionReady =
        contactAsync == null ||
        (contact != null && !contactAsync.isLoading && !contactAsync.hasError);

    return Container(
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(AppBorderRadius.lg),
      ),
      child: Row(
        children: [
          AppAvatar(name: ownerName, radius: 30),
          const SizedBox(width: AppSpacing.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  ownerName,
                  style: theme.textTheme.titleMedium,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                Text(
                  isOwnRoom
                      ? 'This is your listing'
                      : contactAsync?.isLoading == true
                      ? 'Checking contact status…'
                      : contactAsync?.hasError == true
                      ? 'Contact status is temporarily unavailable'
                      : contactBlocked
                      ? 'Messaging is currently unavailable'
                      : 'Contact to know more',
                  style: theme.textTheme.bodySmall,
                ),
              ],
            ),
          ),
          // There is no point in opening a chat with yourself.
          if (!isOwnRoom)
            AppButton(
              label: contact?.blockedByMe == true ? 'Unblock Owner' : 'Message',
              onPressed: !interactionReady
                  ? null
                  : contact?.blockedByMe == true
                  ? () => _unblockOwner(context, contact!.ownerId)
                  : contactBlocked
                  ? null
                  : () => _openChat(context, room),
              isFullWidth: false,
              type: contact?.blockedByMe == true
                  ? ButtonType.primary
                  : ButtonType.secondary,
            ),
        ],
      ),
    );
  }

  /// Removes the student's own block of this listing's owner.
  Future<void> _unblockOwner(BuildContext context, String ownerId) async {
    try {
      await ref.read(conversationRepositoryProvider).unblockUser(ownerId);
      if (!context.mounted) return;
      final currentUserId = ref.read(currentUserProvider)?.uid ?? '';
      invalidateParticipantInteractionProviders(
        ref,
        conversationId: conversationIdForParticipants(currentUserId, ownerId),
        roomId: widget.room.roomId,
      );
      // The room screen does not know which request-backed chat variants are
      // mounted, so clear the family caches as well.
      ref.invalidate(conversationInteractionDetailsProvider);
      ref.invalidate(bookingInteractionDetailsProvider);
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('The owner was unblocked.')));
    } catch (e) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(readableAuthError(e)),
          backgroundColor: Theme.of(context).colorScheme.error,
        ),
      );
    }
  }

  /// Opens the chat with the owner of the room.
  ///
  /// The conversation id is **not** `owner_<uid>`: the conversation document
  /// is named after the two participants (sorted and joined with an
  /// underscore). Pushing a made-up id opened a chat that did not exist —
  /// and because the chat screen looks the other participant up in the
  /// conversation list, the message input never showed up at all.
  Future<void> _openChat(BuildContext context, RoomModel room) async {
    final currentUser = ref.read(currentUserProvider);
    if (currentUser == null) {
      context.push('/login');
      return;
    }

    try {
      final opened = await ref
          .read(conversationRepositoryProvider)
          .openConversation(room.ownerId, roomId: room.roomId);
      if (!context.mounted) return;
      // The recipient is handed over with the route, so that the message
      // input is there right away. The listing context lets the server
      // resolve the correct room title.
      context.push(
        Uri(
          path: '/chat/${opened.conversationId}',
          queryParameters: {'peer': room.ownerId, 'room': room.roomId},
        ).toString(),
      );
    } catch (e) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Could not open the chat: ${readableAuthError(e)}'),
          backgroundColor: Theme.of(context).colorScheme.error,
        ),
      );
    }
  }

  Widget _buildActionButtons(
    BuildContext context,
    RoomModel room,
    User? currentUser,
    UserRole? currentUserRole,
    AsyncValue<RoomContactDetails>? contactAsync,
    bool isAvailable,
    bool isAccepted,
    JoinRequestModel? activeRequest,
    bool sentRequestWasClosed,
  ) {
    final theme = Theme.of(context);
    final contact = contactAsync?.valueOrNull;
    final contactBlocked = contact?.isBlocked ?? false;
    final interactionReady =
        contactAsync == null ||
        (contact != null && !contactAsync.isLoading && !contactAsync.hasError);

    if (currentUser == null) {
      return Row(
        children: [
          Expanded(
            child: AppButton(
              label: 'Login to Book',
              onPressed: () => context.push('/login'),
              type: ButtonType.primary,
            ),
          ),
        ],
      );
    }

    // -------------------------------------------------------------------
    // The owner of a room cannot book it — not even their own room.
    //
    // The server rejects such a request as well, but a button that leads
    // to an error is a bug the user sees. The room is simply shown as
    // "your listing" instead.
    // -------------------------------------------------------------------
    if (room.ownerId == currentUser.uid) {
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.all(AppSpacing.md),
        decoration: BoxDecoration(
          color: theme.colorScheme.primaryContainer,
          borderRadius: BorderRadius.circular(AppBorderRadius.lg),
          border: Border.all(color: theme.colorScheme.primary),
        ),
        child: Row(
          children: [
            Icon(Icons.home_work, color: theme.colorScheme.onPrimaryContainer),
            const SizedBox(width: AppSpacing.sm),
            Expanded(
              child: Text(
                'This is your listing. You cannot book your own room.',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onPrimaryContainer,
                ),
              ),
            ),
          ],
        ),
      );
    }

    // -------------------------------------------------------------------
    // Only students may become tenants.
    //
    // The live role is read from the Firestore profile. While that profile
    // is still loading the action is hidden (fail closed), and an owner or
    // admin never gets a booking button — not even for somebody else's
    // listing. The callable function repeats this check on the server.
    // -------------------------------------------------------------------
    if (currentUserRole == null) {
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.all(AppSpacing.md),
        decoration: BoxDecoration(
          color: theme.colorScheme.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(AppBorderRadius.lg),
        ),
        child: Row(
          children: [
            const SizedBox(
              width: 20,
              height: 20,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
            const SizedBox(width: AppSpacing.sm),
            Expanded(
              child: Text(
                'Checking your booking access…',
                style: theme.textTheme.bodyMedium,
              ),
            ),
          ],
        ),
      );
    }

    if (currentUserRole != UserRole.student) {
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.all(AppSpacing.md),
        decoration: BoxDecoration(
          color: theme.colorScheme.secondaryContainer,
          borderRadius: BorderRadius.circular(AppBorderRadius.lg),
          border: Border.all(color: theme.colorScheme.secondary),
        ),
        child: Row(
          children: [
            Icon(
              Icons.info_outline,
              color: theme.colorScheme.onSecondaryContainer,
            ),
            const SizedBox(width: AppSpacing.sm),
            Expanded(
              child: Text(
                currentUserRole == UserRole.owner
                    ? 'Room owners cannot book rooms. You can manage your own '
                          'listings and booking requests instead.'
                    : 'Only student accounts can book rooms.',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSecondaryContainer,
                ),
              ),
            ),
          ],
        ),
      );
    }

    // -------------------------------------------------------------------
    // A request for this room already exists.
    //
    // The room does not offer a second booking request. A request which is
    // still cancellable shows **"Cancel booking"**; an active booking shows
    // **"You joined this room"** instead.
    //
    // The request that was sent from this screen is remembered, so the
    // button turns around **right away** — the stream of the requests
    // needs a moment to deliver it.
    // -------------------------------------------------------------------
    final requestExists =
        activeRequest != null ||
        (_requestSentForRoomId == room.roomId && !sentRequestWasClosed);

    if (requestExists) {
      final canCancel = activeRequest?.canStudentCancel ?? true;
      final hasJoined = activeRequest?.isAdminReviewed == true;

      // The id of the request that was sent from this screen is known even
      // before the stream delivers it — the button can cancel it right
      // away.
      final requestId = activeRequest?.requestId ?? _requestSentRequestId;

      return Column(
        children: [
          if (hasJoined) ...[
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(AppSpacing.md),
              decoration: BoxDecoration(
                color: theme.colorScheme.primaryContainer,
                borderRadius: BorderRadius.circular(AppBorderRadius.lg),
              ),
              child: Row(
                children: [
                  Icon(
                    Icons.check_circle_outline,
                    color: theme.colorScheme.onPrimaryContainer,
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  Expanded(
                    child: Text(
                      'You joined this room',
                      style: theme.textTheme.titleSmall?.copyWith(
                        color: theme.colorScheme.onPrimaryContainer,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: AppSpacing.sm),
          ],
          // The owner accepted the request — the student may now see where
          // the room is and get there.
          if (isAccepted) ...[
            AppButton(
              label: 'Visit the room',
              icon: const Icon(Icons.location_on_outlined),
              onPressed: () => showRoomVisitSheet(context, room.roomId),
              isFullWidth: true,
            ),
            const SizedBox(height: AppSpacing.sm),
          ],
          if (canCancel) ...[
            AppButton(
              label: 'Cancel booking',
              icon: const Icon(Icons.close),
              onPressed: _busy || requestId == null
                  ? null
                  : () => _cancelBooking(context, requestId),
              isLoading: _busy,
              isFullWidth: true,
              type: ButtonType.danger,
            ),
            const SizedBox(height: AppSpacing.sm),
          ],
          AppButton(
            label: 'Message owner',
            onPressed: !interactionReady || contactBlocked
                ? null
                : () => _openChat(context, room),
            isFullWidth: true,
            type: ButtonType.secondary,
          ),
        ],
      );
    }

    if (!isAvailable) {
      return Container(
        padding: const EdgeInsets.all(AppSpacing.md),
        decoration: BoxDecoration(
          color: Colors.orange.withValues(alpha: 0.1),
          borderRadius: BorderRadius.circular(AppBorderRadius.lg),
          border: Border.all(color: Colors.orange),
        ),
        child: Row(
          children: [
            Icon(Icons.info_outline, color: Colors.orange),
            const SizedBox(width: AppSpacing.sm),
            Expanded(
              child: Text(
                'This room is currently not available for booking',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: Colors.orange,
                ),
              ),
            ),
          ],
        ),
      );
    }

    return Row(
      children: [
        Expanded(
          child: AppButton(
            label: 'Message owner',
            onPressed: !interactionReady || contactBlocked
                ? null
                : () => _openChat(context, room),
            type: ButtonType.secondary,
          ),
        ),
        const SizedBox(width: AppSpacing.md),
        Expanded(
          // The button leans towards the pointer, so the eye is led to
          // the one action the student wants here.
          child: MagneticButton(
            child: AppButton(
              label: 'Request to Book',
              onPressed: _busy || !interactionReady || contactBlocked
                  ? null
                  : () => _showBookingDialog(context, room),
              isLoading: _busy,
              type: ButtonType.primary,
            ),
          ),
        ),
      ],
    );
  }

  /// Opens the booking dialog and follows up when the request was sent.
  ///
  /// The screen stays on the room: the button turns into "Cancel booking"
  /// right away, so the student sees that the request went through. The
  /// list of the requests is one tap away.
  Future<void> _showBookingDialog(BuildContext context, RoomModel room) async {
    // The messenger is looked up **before** the dialog is opened: the screen
    // is replaced by the requests screen afterwards, and the lookup must not
    // happen on a context that is on its way out.
    final messenger = ScaffoldMessenger.of(context);

    final result = await showDialog<Object?>(
      context: context,
      builder: (dialogContext) => _BookingDialog(room: room),
    );

    if (!context.mounted) return;

    // -------------------------------------------------------------------
    // The request already existed — the server refused a second one.
    //
    // That is not an error the student has to understand: the button turns
    // into "Cancel booking" and the request that is already there is
    // shown.
    // -------------------------------------------------------------------
    if (result is _BookingOutcome && result.duplicate) {
      ref.invalidate(myJoinRequestsProvider);
      messenger.showSnackBar(
        SnackBar(
          content: const Text(
            'You have already requested this room — you can cancel the '
            'request below.',
          ),
          backgroundColor: Theme.of(context).colorScheme.error,
        ),
      );
      return;
    }

    if (result is! _BookingOutcome) return;

    // The button turns into "Cancel booking" right away.
    setState(() {
      _requestSentForRoomId = room.roomId;
      _requestSentRequestId = result.requestId;
      _busy = false;
    });
    ref.invalidate(myJoinRequestsProvider);

    messenger.showSnackBar(
      bookingRequestSentSnackBar(
        // The router is used instead of the context of this screen: the
        // action can be pressed long after the room was left, and a context
        // of a disposed widget throws instead of navigating.
        onViewRequests: () => ref.read(routerProvider).go('/student/requests'),
      ),
    );
  }

  /// Cancels the booking of this room.
  ///
  /// The student is asked first — a cancellation cannot be undone.
  Future<void> _cancelBooking(BuildContext context, String requestId) async {
    // The messenger and the colour are taken **before** the dialog is
    // opened: the context of the button must not be used after the `await`.
    final messenger = ScaffoldMessenger.of(context);
    final errorColor = Theme.of(context).colorScheme.error;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Cancel booking?'),
        content: const Text(
          'Your request for this room will be withdrawn. You can ask for the '
          'room again later.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Keep booking'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Cancel booking'),
          ),
        ],
      ),
    );

    if (confirmed != true || !mounted) return;

    setState(() => _busy = true);

    try {
      await ref
          .read(studentJoinRequestProvider)
          .cancelJoinRequest(
            requestId,
            reason: 'Cancelled by the student from the room page',
          );
      if (!mounted) return;
      setState(() {
        _busy = false;
        _requestSentForRoomId = null;
        _requestSentRequestId = null;
      });
      ref.invalidate(myJoinRequestsProvider);
      messenger.showSnackBar(
        const SnackBar(
          content: Text('Booking cancelled'),
          backgroundColor: Colors.green,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      messenger.showSnackBar(
        SnackBar(
          content: Text(readableAuthError(e)),
          backgroundColor: errorColor,
        ),
      );
    }
  }

  String _formatDate(DateTime date) {
    return '${date.day}/${date.month}/${date.year}';
  }
}

/// What the booking dialog tells the room page.
class _BookingOutcome {
  /// The request was sent — and this is its id.
  final String requestId;

  /// A request for this room already existed.
  final bool duplicate;

  const _BookingOutcome.created(this.requestId) : duplicate = false;

  const _BookingOutcome.duplicateExisting() : requestId = '', duplicate = true;
}

class _BookingDialog extends ConsumerStatefulWidget {
  final RoomModel room;

  const _BookingDialog({required this.room});

  @override
  ConsumerState<_BookingDialog> createState() => _BookingDialogState();
}

class _BookingDialogState extends ConsumerState<_BookingDialog> {
  bool _isProcessing = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final room = widget.room;

    // The fee percentage is a platform setting — the admin can change it, so
    // it is read from Firestore instead of being hardcoded.
    final settings =
        ref.watch(platformSettingsProvider).valueOrNull ??
        PlatformSettings.fallback;
    final feePercentage = settings.feePercentage;
    final ownerPaysFee = settings.ownerPays;
    // Round the same way the server's commissionFor() does.
    final platformFee = roundedCommissionAmount(
      room.monthlyRent,
      feePercentage,
    );

    // While the request is on its way the dialog must not be dismissed:
    // closing it with the back button or the barrier would leave the
    // completion callback without a dialog and the navigation below would
    // pop the room page instead.
    return PopScope(
      canPop: !_isProcessing,
      child: AlertDialog(
        title: const Text('Request to book'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Room: ${room.title}', style: theme.textTheme.titleMedium),
              Text(
                'Location: ${room.location.shortAddress}',
                style: theme.textTheme.bodyMedium,
              ),
              const SizedBox(height: AppSpacing.md),
              Row(
                children: [
                  Text('Monthly Rent: ', style: theme.textTheme.bodyMedium),
                  Text(
                    AppFormatters.formatCurrency(room.monthlyRent),
                    style: theme.textTheme.titleMedium?.copyWith(
                      color: theme.colorScheme.primary,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: AppSpacing.xs),
              Row(
                children: [
                  Text(
                    '${feePercentage.toStringAsFixed(0)}% Platform Fee: ',
                    style: theme.textTheme.bodyMedium,
                  ),
                  Text(
                    AppFormatters.formatCurrency(platformFee),
                    style: theme.textTheme.titleMedium?.copyWith(
                      color: theme.colorScheme.primary,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: AppSpacing.xs),
              Text(
                ownerPaysFee
                    ? 'Paid once by the room owner after you confirm the booking — nothing is charged now.'
                    : 'Paid once by you after the owner approves and you confirm the request — nothing is charged now.',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: AppSpacing.xs),
              Row(
                children: [
                  Text('Security Deposit: ', style: theme.textTheme.bodyMedium),
                  Text(
                    AppFormatters.formatCurrency(room.securityDeposit),
                    style: theme.textTheme.bodyMedium,
                  ),
                ],
              ),
              const SizedBox(height: AppSpacing.lg),
              Container(
                padding: const EdgeInsets.all(AppSpacing.md),
                decoration: BoxDecoration(
                  color: theme.colorScheme.primaryContainer,
                  borderRadius: BorderRadius.circular(AppBorderRadius.md),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'How booking works:',
                      style: theme.textTheme.labelLarge,
                    ),
                    const SizedBox(height: AppSpacing.xs),
                    Text(
                      '• You send a request — nothing is charged right now',
                      style: theme.textTheme.bodySmall,
                    ),
                    Text(
                      '• The owner reviews and approves your request',
                      style: theme.textTheme.bodySmall,
                    ),
                    Text(
                      '• You confirm the request to proceed',
                      style: theme.textTheme.bodySmall,
                    ),
                    Text(
                      ownerPaysFee
                          ? '• The room owner then pays the ${feePercentage.toStringAsFixed(0)}% platform fee '
                                '(${AppFormatters.formatCurrency(platformFee)}) via UPI to ${AppConstants.platformUpiName}'
                          : '• You then pay the ${feePercentage.toStringAsFixed(0)}% platform fee '
                                '(${AppFormatters.formatCurrency(platformFee)}) via UPI to ${AppConstants.platformUpiName}',
                      style: theme.textTheme.bodySmall,
                    ),
                    Text(
                      '• UPI: ${AppConstants.platformUpiVpa}',
                      style: theme.textTheme.bodySmall,
                    ),
                    Text(
                      '• The room is activated once our team verifies the payment',
                      style: theme.textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: _isProcessing ? null : () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: _isProcessing ? null : () => _processBooking(),
            child: _isProcessing
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Text('Send Request'),
          ),
        ],
      ),
    );
  }

  Future<void> _processBooking() async {
    setState(() => _isProcessing = true);

    try {
      final room = widget.room;
      final currentUser = ref.read(currentUserProvider);
      if (currentUser == null) throw Exception('User not logged in');

      // The navigator is taken before the request is sent: the context of
      // the dialog must not be used after the `await`.
      final navigator = Navigator.of(context);

      // Create the join request. The platform fee is *not* charged here —
      // the owner has to approve first, and only then does the student get
      // a server-issued payment link from the "My Requests" screen.
      final request = await ref
          .read(studentJoinRequestProvider)
          .createJoinRequest(roomId: room.roomId);

      // The dialog is closed with the result — the screen that opened it
      // then turns the button into "Cancel booking". The id of the request
      // comes with it, so the button can cancel it right away — the stream
      // of the requests needs a moment to deliver it.
      //
      // The route below this dialog must never be popped by a late answer:
      // if the dialog was removed (for example because the whole page went
      // away), simply drop the result.
      if (!mounted) return;
      navigator.pop(_BookingOutcome.created(request.requestId));
    } catch (e) {
      if (!mounted) return;

      // -------------------------------------------------------------------
      // A request for this room already exists.
      //
      // The server refuses a second request with "You have already
      // requested to join this room". That is not a failure the student has
      // to understand — the room page turns the button into "Cancel
      // booking" and shows the request that is already there.
      // -------------------------------------------------------------------
      final message = readableAuthError(e);
      if (message.toLowerCase().contains('already requested')) {
        Navigator.of(context).pop(const _BookingOutcome.duplicateExisting());
        return;
      }

      setState(() => _isProcessing = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Request failed: $message'),
          backgroundColor: Theme.of(context).colorScheme.error,
        ),
      );
    }
  }
}

class _InfoChip extends StatelessWidget {
  final String label;
  final IconData icon;

  const _InfoChip({required this.label, required this.icon});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Chip(
      label: Text(label),
      avatar: Icon(icon, size: 16, color: theme.colorScheme.primary),
    );
  }
}
