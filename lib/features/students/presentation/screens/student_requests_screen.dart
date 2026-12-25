import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../core/index.dart';
import '../../../../../firebase/index.dart';
import '../../../../../models/join_request_model.dart';
import '../../../messaging/presentation/providers/messaging_providers.dart';
import '../../../messaging/presentation/widgets/interaction_status_notice.dart';
import '../../../payments/presentation/widgets/platform_fee_sheet.dart';
import '../../../reviews/presentation/screens/room_reviews_screen.dart';
import '../providers/student_providers.dart';
import '../widgets/room_visit_sheet.dart';

/// Standalone screen with every join request the student has sent.
///
/// The payment itself is server-authoritative: the app only launches a UPI
/// intent that the Cloud Function issued, and the reference the student
/// enters is recorded as *submitted* — an admin has to verify it before the
/// booking is activated.
class StudentRequestsScreen extends ConsumerWidget {
  const StudentRequestsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('My Requests'),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            onPressed: () => ref.invalidate(myJoinRequestsProvider),
          ),
        ],
      ),
      body: const StudentRequestsView(),
    );
  }
}

/// The request list. Used both as a standalone screen body and as the
/// "Requests" tab inside the joined-rooms screen.
class StudentRequestsView extends ConsumerStatefulWidget {
  const StudentRequestsView({super.key});

  @override
  ConsumerState<StudentRequestsView> createState() =>
      _StudentRequestsViewState();
}

class _StudentRequestsViewState extends ConsumerState<StudentRequestsView> {
  String? _busyRequestId;
  String? _busyAction;

  void _beginBusy(String requestId, String action) {
    setState(() {
      _busyRequestId = requestId;
      _busyAction = action;
    });
  }

  void _endBusy() {
    if (!mounted) return;
    setState(() {
      _busyRequestId = null;
      _busyAction = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final requestsAsync = ref.watch(myJoinRequestsProvider);

    return requestsAsync.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (error, stackTrace) {
        // The reason is logged: the screen itself keeps a friendly message,
        // but a support request needs the real cause.
        AppLogger.error(
          'Could not load the join requests of the student',
          error: error,
          stackTrace: stackTrace,
        );
        return Center(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                Icons.error_outline,
                size: 64,
                color: Theme.of(context).colorScheme.error,
              ),
              const SizedBox(height: AppSpacing.md),
              const Text('Could not load your requests'),
              const SizedBox(height: AppSpacing.md),
              TextButton(
                onPressed: () => ref.invalidate(myJoinRequestsProvider),
                child: const Text('Retry'),
              ),
            ],
          ),
        );
      },
      data: (requests) {
        if (requests.isEmpty) {
          return EmptyState(
            icon: Icons.inbox_outlined,
            title: 'No Requests Yet',
            message:
                'When you request a room it will show up here, together with '
                'the platform fee status.',
            actionLabel: 'Browse Rooms',
            onAction: () => context.go('/student/search'),
          );
        }

        return RefreshIndicator(
          onRefresh: () async {
            // The indicator has to wait for the **new** data —
            // `invalidate` returns nothing, so the spinner
            // disappeared while the list was still loading.
            final _ = await ref.refresh(myJoinRequestsProvider.future);
          },
          child: ListView.builder(
            padding: const EdgeInsets.all(AppSpacing.md),
            itemCount: requests.length,
            itemBuilder: (context, index) {
              final request = requests[index];
              return Padding(
                padding: const EdgeInsets.only(bottom: AppSpacing.md),
                child: _StudentRequestCard(
                  request: request,
                  isBusy: _busyRequestId == request.requestId,
                  busyAction: _busyRequestId == request.requestId
                      ? _busyAction
                      : null,
                  onConfirm: () => _confirmRequest(request),
                  onPay: () => _startPayment(request),
                  onCancel: () => _cancelRequest(request),
                  onOpenRoom: () => context.push('/room/${request.roomId}'),
                  onVisit: () => showRoomVisitSheet(context, request.roomId),
                  onReview: () => openRoomReviews(context, request.roomId),
                  onMessage: () => _openChat(request),
                  onToggleBlock: (name, blockedByMe) =>
                      _toggleBlock(request, name, blockedByMe),
                ),
              );
            },
          ),
        );
      },
    );
  }

  /// Confirms the request after the owner accepted it.
  ///
  /// Student confirmation and payment submission are deliberately separate:
  /// the platform fee becomes payable only after this transition succeeds.
  Future<void> _confirmRequest(JoinRequestModel request) async {
    _beginBusy(request.requestId, 'confirm');
    try {
      await ref
          .read(studentJoinRequestProvider)
          .studentConfirmJoin(request.requestId);
      if (!mounted) return;
      ref.invalidate(myJoinRequestsProvider);
      _showSnack(
        request.platformFeePayer == 'owner'
            ? 'Request confirmed — waiting for the owner to submit the platform fee'
            : 'Request confirmed — submit the platform fee for verification',
        isError: false,
      );
    } catch (e) {
      if (!mounted) return;
      _showSnack(readableAuthError(e), isError: true);
    } finally {
      _endBusy();
    }
  }

  Future<void> _startPayment(JoinRequestModel request) async {
    _beginBusy(request.requestId, 'pay');
    try {
      await _showPaymentSheet(request);
    } catch (e) {
      if (!mounted) return;
      _showSnack(readableAuthError(e), isError: true);
    } finally {
      _endBusy();
    }
  }

  Future<void> _showPaymentSheet(JoinRequestModel request) async {
    final submitted = await showPlatformFeeSheet(context, request);

    if (!mounted) return;
    if (submitted == true) {
      ref.invalidate(myJoinRequestsProvider);
      _showSnack(
        'Payment submitted for verification — awaiting admin verification.',
        isError: false,
      );
    }
  }

  Future<void> _cancelRequest(JoinRequestModel request) async {
    final reason = await showDialog<String>(
      context: context,
      builder: (context) => const _CancelRequestDialog(),
    );
    if (reason == null || !mounted) return;

    _beginBusy(request.requestId, 'cancel');
    try {
      await ref
          .read(studentJoinRequestProvider)
          .cancelJoinRequest(request.requestId, reason: reason);
      if (!mounted) return;
      ref.invalidate(myJoinRequestsProvider);
      _showSnack('Request cancelled', isError: false);
    } catch (e) {
      if (!mounted) return;
      _showSnack(readableAuthError(e), isError: true);
    } finally {
      _endBusy();
    }
  }

  /// Opens the verified conversation for this owner and listing.
  Future<void> _openChat(JoinRequestModel request) async {
    _beginBusy(request.requestId, 'message');
    try {
      final opened = await ref
          .read(conversationRepositoryProvider)
          .openConversation(
            request.ownerId,
            roomId: request.roomId,
            requestId: request.requestId,
          );
      if (!mounted) return;
      context.push(
        Uri(
          path: '/chat/${opened.conversationId}',
          queryParameters: {
            'peer': request.ownerId,
            'room': request.roomId,
            'request': request.requestId,
          },
        ).toString(),
      );
    } catch (e) {
      if (!mounted) return;
      _showSnack(readableAuthError(e), isError: true);
    } finally {
      _endBusy();
    }
  }

  /// Blocks or unblocks the owner on the other side of this request.
  Future<void> _toggleBlock(
    JoinRequestModel request,
    String ownerName,
    bool blockedByMe,
  ) async {
    final shouldChange = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(blockedByMe ? 'Unblock $ownerName?' : 'Block $ownerName?'),
        content: Text(
          blockedByMe
              ? 'You will be able to exchange messages and continue this '
                    'booking.'
              : 'You will not be able to exchange new messages or advance '
                    'this booking until you unblock $ownerName.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(blockedByMe ? 'Unblock' : 'Block'),
          ),
        ],
      ),
    );
    if (shouldChange != true || !mounted) return;

    _beginBusy(request.requestId, 'block');
    try {
      final repository = ref.read(conversationRepositoryProvider);
      if (blockedByMe) {
        await repository.unblockUser(request.ownerId);
      } else {
        await repository.blockUser(
          request.ownerId,
          requestId: request.requestId,
        );
      }
      if (!mounted) return;
      invalidateParticipantInteractionProviders(
        ref,
        conversationId: conversationIdForParticipants(
          request.studentId,
          request.ownerId,
        ),
        roomId: request.roomId,
        requestId: request.requestId,
      );
      ref.invalidate(myJoinRequestsProvider);
      _showSnack(
        blockedByMe ? '$ownerName was unblocked.' : '$ownerName was blocked.',
        isError: false,
      );
    } catch (e) {
      if (!mounted) return;
      _showSnack(readableAuthError(e), isError: true);
    } finally {
      _endBusy();
    }
  }

  void _showSnack(String message, {required bool isError}) {
    final theme = Theme.of(context);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: isError ? theme.colorScheme.error : null,
      ),
    );
  }
}

/// One request card.
class _StudentRequestCard extends ConsumerWidget {
  final JoinRequestModel request;
  final bool isBusy;
  final String? busyAction;
  final VoidCallback onConfirm;
  final VoidCallback onPay;
  final VoidCallback onCancel;
  final VoidCallback onOpenRoom;
  final VoidCallback onVisit;
  final VoidCallback onReview;
  final VoidCallback onMessage;
  final void Function(String name, bool blockedByMe) onToggleBlock;

  const _StudentRequestCard({
    required this.request,
    required this.isBusy,
    this.busyAction,
    required this.onConfirm,
    required this.onPay,
    required this.onCancel,
    required this.onOpenRoom,
    required this.onVisit,
    required this.onReview,
    required this.onMessage,
    required this.onToggleBlock,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final roomAsync = ref.watch(roomProvider(request.roomId));
    final room = roomAsync.valueOrNull;
    final detailsAsync = ref.watch(
      bookingInteractionDetailsProvider(request.requestId),
    );
    final details = detailsAsync.valueOrNull;
    // The server-resolved metadata is authoritative. The request fields are
    // only a fallback for the short time before the callable has answered;
    // they may contain an older name or title.
    final ownerName = details?.ownerName.trim().isNotEmpty == true
        ? details!.ownerName.trim()
        : request.ownerName.trim().isNotEmpty
        ? request.ownerName.trim()
        : request.ownerId;
    final roomTitle = details?.roomTitle.trim().isNotEmpty == true
        ? details!.roomTitle.trim()
        : room?.title.trim().isNotEmpty == true
        ? room!.title.trim()
        : request.roomTitle.trim().isNotEmpty
        ? request.roomTitle.trim()
        : request.roomId;
    final isBlocked = details?.isBlocked ?? false;
    final blockedByMe = details?.blockedByMe ?? false;
    final blockedMe = details?.blockedMe ?? false;
    // The server owns the current block state. Until it has answered, every
    // action which advances the interaction stays disabled. A refresh is
    // also a loading state: a previously cached value must not keep an
    // action enabled while the server is revalidating it.
    final interactionReady =
        details != null && !detailsAsync.isLoading && !detailsAsync.hasError;
    final progressionBlocked = !interactionReady || isBlocked;

    final fee = request.commissionAmount;
    final paymentStatus = request.advancePaymentStatus;
    final canPay = _canPay;

    // When the room owner settles the platform fee, the student does not
    // pay anything to the platform — they only confirm the booking.
    final ownerPaysFee = request.platformFeePayer == 'owner';

    return AppCard(
      margin: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      roomTitle,
                      style: theme.textTheme.titleMedium,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Owner: $ownerName',
                      style: theme.textTheme.bodySmall,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    Text(
                      AppFormatters.formatRelativeTime(request.createdAt),
                      style: theme.textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: AppSpacing.sm,
                  vertical: AppSpacing.xs,
                ),
                decoration: BoxDecoration(
                  color: statusColors(
                    context,
                    joinRequestTone(request.status),
                  ).container,
                  borderRadius: BorderRadius.circular(AppBorderRadius.full),
                ),
                child: Text(
                  request.status.label,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: _statusColor(context, request.status),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.md),
          if (isBlocked) ...[
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(AppSpacing.sm),
              decoration: BoxDecoration(
                color: theme.colorScheme.errorContainer,
                borderRadius: BorderRadius.circular(AppBorderRadius.md),
              ),
              child: Text(
                blockedByMe && blockedMe
                    ? 'You and $ownerName have blocked each other.'
                    : blockedByMe
                    ? 'You blocked $ownerName. Unblock them to continue.'
                    : '$ownerName blocked you. You can still cancel this '
                          'request.',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onErrorContainer,
                ),
              ),
            ),
            const SizedBox(height: AppSpacing.md),
          ],
          Text(
            'Rent: ${AppFormatters.formatCurrency(request.monthlyRentAtJoin)}/month',
            style: theme.textTheme.bodyMedium,
          ),
          const SizedBox(height: AppSpacing.xs),
          Text(
            request.platformCutTaken
                ? 'Platform fee: settled — the rent goes directly to the '
                      'room owner'
                : ownerPaysFee
                ? 'Platform fee (${request.commissionPercentageAtJoin.toStringAsFixed(0)}%): '
                      '${AppFormatters.formatCurrency(fee)} — payer: room owner'
                : 'Platform fee (${request.commissionPercentageAtJoin.toStringAsFixed(0)}%): '
                      '${AppFormatters.formatCurrency(fee)} — payer: student',
            style: theme.textTheme.bodySmall,
          ),
          const SizedBox(height: AppSpacing.md),
          _PaymentStatusBanner(request: request, paymentStatus: paymentStatus),
          if (!interactionReady) ...[
            const SizedBox(height: AppSpacing.md),
            InteractionStatusNotice(
              isLoading: detailsAsync.isLoading,
              onRetry: () => ref.invalidate(
                bookingInteractionDetailsProvider(request.requestId),
              ),
            ),
          ],
          if (request.rejectionReason != null &&
              request.rejectionReason!.trim().isNotEmpty) ...[
            const SizedBox(height: AppSpacing.sm),
            Text(
              'Reason: ${request.rejectionReason}',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.error,
              ),
            ),
          ],
          const SizedBox(height: AppSpacing.md),
          // The buttons are put in a `Wrap` and not in a `Row`: with the
          // extra "Visit" and "Review" buttons three of them did not fit on
          // a narrow phone any more.
          Wrap(
            spacing: AppSpacing.sm,
            runSpacing: AppSpacing.sm,
            children: [
              _actionButton('View Room', onOpenRoom, ButtonType.secondary),
              _actionButton(
                'Message owner',
                isBusy || progressionBlocked ? null : onMessage,
                ButtonType.secondary,
                action: 'message',
              ),
              if (blockedByMe)
                _actionButton(
                  'Unblock owner',
                  isBusy || !interactionReady
                      ? null
                      : () => onToggleBlock(ownerName, true),
                  ButtonType.primary,
                  action: 'block',
                )
              else if (!blockedMe)
                _actionButton(
                  'Block owner',
                  isBusy || !interactionReady
                      ? null
                      : () => onToggleBlock(ownerName, false),
                  ButtonType.danger,
                  action: 'block',
                ),
              // Once the owner accepted the request the student knows where
              // the room is and may review it.
              if (request.isOwnerAccepted) ...[
                _actionButton('Visit room', onVisit, ButtonType.primary),
                _actionButton('Write a review', onReview, ButtonType.secondary),
              ],
              if (request.status == JoinRequestStatus.ownerConfirmed)
                _actionButton(
                  'Confirm Request',
                  isBusy || progressionBlocked ? null : onConfirm,
                  ButtonType.primary,
                  action: 'confirm',
                ),
              if (canPay)
                _actionButton(
                  paymentStatus == PaymentStatus.rejected
                      ? 'Pay Again'
                      : 'Pay Platform Fee',
                  isBusy || progressionBlocked ? null : onPay,
                  ButtonType.primary,
                  action: 'pay',
                ),
              // A student may withdraw only before the booking is activated.
              // After activation, the room owner or an administrator ends
              // the joined room by making the listing available again.
              if (canCancel)
                _actionButton(
                  'Cancel',
                  isBusy ? null : onCancel,
                  ButtonType.danger,
                  action: 'cancel',
                ),
            ],
          ),
        ],
      ),
    );
  }

  /// Whether the student may still withdraw this booking request.
  ///
  /// Once the booking is activated the room is joined and cannot be
  /// cancelled from the student side.
  bool get canCancel => request.canStudentCancel && !isClosed;

  /// Whether the request is over — it was declined, cancelled or closed
  /// automatically by the server.
  bool get isClosed => request.isClosed;

  /// One button of the action row.
  ///
  /// The pressed action shows a progress ring while the backend verifies the
  /// transition, so confirming or cancelling never looks unresponsive.
  Widget _actionButton(
    String label,
    VoidCallback? onPressed,
    ButtonType type, {
    String? action,
  }) {
    return SizedBox(
      width: 150,
      child: AppButton(
        label: label,
        onPressed: onPressed,
        isLoading: isBusy && action != null && busyAction == action,
        isFullWidth: true,
        type: type,
      ),
    );
  }

  /// The fee can be paid only after the owner and the student have both
  /// confirmed, and only when the student is the payer.
  bool get _canPay {
    if (request.status != JoinRequestStatus.studentConfirmed) return false;
    if (request.platformFeePayer == 'owner') return false;
    if (request.advancePaid) return false;
    if (request.advancePaymentStatus == PaymentStatus.submitted) return false;
    if (request.advancePaymentStatus == PaymentStatus.verified) return false;
    // Still payable while the payment is missing or was rejected.
    return request.advancePaymentStatus == null ||
        request.advancePaymentStatus == PaymentStatus.rejected;
  }

  Color _statusColor(BuildContext context, JoinRequestStatus status) =>
      statusColors(context, joinRequestTone(status)).onAccent;
}

/// Asks the student whether they really want to cancel — and why.
class _CancelRequestDialog extends StatefulWidget {
  const _CancelRequestDialog();

  @override
  State<_CancelRequestDialog> createState() => _CancelRequestDialogState();
}

class _CancelRequestDialogState extends State<_CancelRequestDialog> {
  final _reasonController = TextEditingController();

  @override
  void dispose() {
    _reasonController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Cancel request?'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'The owner will be notified that you are no longer interested.',
          ),
          const SizedBox(height: AppSpacing.md),
          TextField(
            controller: _reasonController,
            maxLines: 3,
            decoration: const InputDecoration(
              labelText: 'Reason (optional)',
              hintText: 'Let the owner know why',
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Keep it'),
        ),
        FilledButton(
          onPressed: () =>
              Navigator.pop(context, _reasonController.text.trim()),
          child: const Text('Cancel request'),
        ),
      ],
    );
  }
}

/// Explains where the payment stands.
class _PaymentStatusBanner extends StatelessWidget {
  final JoinRequestModel request;
  final PaymentStatus? paymentStatus;

  const _PaymentStatusBanner({
    required this.request,
    required this.paymentStatus,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    // An availability release ends an active booking without rewriting its
    // payment history. The request is closed now; it is not waiting for an
    // activation that will never happen again.
    if (request.status == JoinRequestStatus.cancelled &&
        (request.advancePaid ||
            paymentStatus == PaymentStatus.verified ||
            request.platformCutTaken)) {
      return _banner(
        context,
        icon: Icons.event_busy_outlined,
        color: Colors.teal,
        title: 'Booking ended — payment history retained',
        subtitle:
            'This booking is no longer active. Payment and invoice history '
            'remain unchanged; no refund is implied.',
      );
    }

    // `adminReviewed` is the only request state that makes the room joined.
    // The legacy `admin_reviewed` spelling is normalised by the model before
    // it reaches this screen.
    if (request.status == JoinRequestStatus.adminReviewed) {
      return _banner(
        context,
        icon: Icons.task_alt,
        color: Colors.teal,
        title: 'Booking activated — room joined',
        subtitle:
            'The request is Admin Reviewed and the room is active. It now '
            'appears in Joined Rooms.',
      );
    }

    // An auto-closed request is terminal even when a payment was submitted
    // before it closed — that payment will be rejected, never verified.
    if (request.status == JoinRequestStatus.autoClosed) {
      final roomTaken = request.autoCloseReason == 'roomTaken';
      final submittedNote = paymentStatus == PaymentStatus.submitted
          ? ' A payment you submitted is awaiting rejection by the admin.'
          : '';
      return _banner(
        context,
        icon: Icons.event_busy_outlined,
        color: Colors.grey,
        title: roomTaken
            ? 'Booking closed — room taken'
            : 'Booking closed — payment window expired',
        subtitle:
            '${roomTaken ? 'Another student paid for and booked this room first' : 'The platform fee was not paid within 24 hours of owner acceptance'}, so this request was closed automatically.$submittedNote No further payment is due.',
      );
    }

    if (paymentStatus == PaymentStatus.submitted) {
      return _banner(
        context,
        icon: Icons.hourglass_top,
        color: Colors.blue,
        title: 'Payment submitted — awaiting verification',
        subtitle:
            'Ref: ${request.advancePaymentReference ?? '-'}. The submission is '
            'awaiting admin verification. The room is not active until the '
            'payment is verified.',
      );
    }

    if (request.advancePaid || paymentStatus == PaymentStatus.verified) {
      return _banner(
        context,
        icon: Icons.verified,
        color: Colors.green,
        title: 'Payment verified — awaiting booking activation',
        subtitle:
            'The payment was verified, but this request is not yet Admin '
            'Reviewed. The room is not joined yet.',
      );
    }

    if (paymentStatus == PaymentStatus.rejected) {
      return _banner(
        context,
        icon: Icons.error_outline,
        color: Colors.red,
        title: 'Payment rejected — awaiting payment again',
        subtitle: request.platformFeePayer == 'owner'
            ? 'The owner must resubmit the platform fee for verification. The '
                  'room stays inactive until the payment is verified.'
            : 'Check the transaction reference and submit the payment again. '
                  'The room stays inactive until the payment is verified.',
      );
    }

    if (request.status == JoinRequestStatus.ownerConfirmed) {
      return _banner(
        context,
        icon: Icons.check_circle_outline,
        color: Colors.green,
        title: 'Owner accepted — your confirmation is required',
        subtitle:
            'The owner accepted your request. Confirm your request next. The '
            'platform fee becomes payable only after your confirmation.',
      );
    }

    if (request.status == JoinRequestStatus.studentConfirmed) {
      return _banner(
        context,
        icon: Icons.check_circle_outline,
        color: Colors.blue,
        title: 'Student confirmed — payment required',
        subtitle: request.platformFeePayer == 'owner'
            ? 'The room owner must now submit the platform fee for admin '
                  'verification. The room is activated only after verification.'
            : 'Submit the '
                  '${AppFormatters.formatCurrency(request.commissionAmount)} '
                  'platform fee for admin verification. The room is activated '
                  'only after verification.',
      );
    }

    if (request.status == JoinRequestStatus.pending) {
      return _banner(
        context,
        icon: Icons.schedule,
        color: Colors.orange,
        title: 'Waiting for the owner',
        subtitle:
            'The owner must approve your request first. The platform fee is '
            'not payable yet.',
      );
    }

    if (request.status == JoinRequestStatus.rejected) {
      return _banner(
        context,
        icon: Icons.cancel_outlined,
        color: Colors.grey,
        title: 'Request declined',
        subtitle: 'The owner declined this request. No payment is due.',
      );
    }

    if (request.status == JoinRequestStatus.cancelled) {
      return _banner(
        context,
        icon: Icons.cancel_outlined,
        color: Colors.grey,
        title: 'Request cancelled',
        subtitle: 'This request was cancelled. No payment is due.',
      );
    }

    return _banner(
      context,
      icon: Icons.info_outline,
      color: theme.colorScheme.onSurfaceVariant,
      title: 'Waiting for the next step',
      subtitle: 'No platform fee has been submitted for this request yet.',
    );
  }

  Widget _banner(
    BuildContext context, {
    required IconData icon,
    required Color color,
    required String title,
    required String subtitle,
  }) {
    final theme = Theme.of(context);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(AppBorderRadius.md),
        border: Border.all(color: color.withValues(alpha: 0.25)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 20, color: color),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: theme.textTheme.labelLarge?.copyWith(color: color),
                ),
                const SizedBox(height: 2),
                Text(subtitle, style: theme.textTheme.bodySmall),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
