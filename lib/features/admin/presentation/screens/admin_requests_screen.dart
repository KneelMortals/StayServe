import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../core/index.dart';
import '../../../../models/join_request_model.dart';
import '../../../messaging/presentation/providers/messaging_providers.dart';
import '../providers/admin_providers.dart';
import '../widgets/admin_scaffold.dart';

class AdminRequestsScreen extends ConsumerStatefulWidget {
  const AdminRequestsScreen({super.key});

  @override
  ConsumerState<AdminRequestsScreen> createState() =>
      _AdminRequestsScreenState();
}

class _AdminRequestsScreenState extends ConsumerState<AdminRequestsScreen> {
  /// Currently applied status filter. `null` means "all statuses".
  JoinRequestStatus? _statusFilter;

  /// The request whose cancellation is currently running.
  ///
  /// Only one request may be changed at a time. The id keeps the rest of the
  /// list responsive while the server verifies the state transition.
  String? _busyRequestId;

  @override
  Widget build(BuildContext context) {
    final requestsAsync = ref.watch(adminJoinRequestsProvider(_statusFilter));

    return AdminScaffold(
      title: 'Booking Requests',
      actions: [
        IconButton(
          icon: const Icon(Icons.filter_list),
          tooltip: 'Filter by status',
          onPressed: () => _showStatusFilter(context),
        ),
      ],
      body: requestsAsync.when(
        data: (requests) {
          if (requests.isEmpty) {
            return const Center(child: Text('No booking requests found'));
          }
          return RefreshIndicator(
            onRefresh: () async {
              // The indicator has to wait for the **new** data —
              // `invalidate` returns nothing, so the spinner disappeared
              // while the list was still loading.
              final _ = await ref.refresh(
                adminJoinRequestsProvider(_statusFilter).future,
              );
            },
            child: ListView.builder(
              padding: const EdgeInsets.all(AppSpacing.md),
              itemCount: requests.length,
              itemBuilder: (context, index) {
                final request = requests[index];
                return _AdminRequestCard(
                  request: request,
                  isCancelling: _busyRequestId == request.requestId,
                  actionsDisabled: _busyRequestId != null,
                  onOpenPayments: () => context.go('/admin/payments'),
                  onCancel: () => _confirmCancelRequest(request),
                );
              },
            ),
          );
        },
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (error, stack) => Center(child: Text('Error: $error')),
      ),
    );
  }

  /// Asks for confirmation and cancels one open booking request.
  ///
  /// The reason is optional, but it is sent to the server and shown to the
  /// student and the room owner in their notification.
  Future<void> _confirmCancelRequest(JoinRequestModel request) async {
    final result = await showDialog<({bool confirmed, String reason})>(
      context: context,
      builder: (_) => _CancelRequestDialog(request: request),
    );
    if (result == null || !result.confirmed || !mounted) return;

    setState(() => _busyRequestId = request.requestId);
    try {
      final error = await ref
          .read(adminControllerProvider.notifier)
          .cancelJoinRequest(
            request.requestId,
            reason: result.reason.trim().isEmpty ? null : result.reason.trim(),
          );
      if (!mounted) return;
      if (context.showErrorIfAny(error)) return;

      context.showSuccessSnackBar(
        'Booking request ${request.requestId} was cancelled.',
      );
    } finally {
      if (mounted) {
        setState(() => _busyRequestId = null);
      }
    }
  }

  Future<void> _showStatusFilter(BuildContext context) async {
    final selected = await RadioFilterSheet.show<JoinRequestStatus>(
      context,
      title: 'Filter by Status',
      options: JoinRequestStatus.values,
      labelBuilder: (status) => status.label,
      allLabel: 'All Statuses',
      initialValue: _statusFilter,
    );
    if (!mounted) return;
    setState(() => _statusFilter = selected);
  }
}

/// Confirms an administrator cancellation and captures an optional reason.
///
/// The controller belongs to this dialog state and is disposed with it. A
/// controller created by the screen would leak every time an administrator
/// opened the confirmation dialog.
class _CancelRequestDialog extends StatefulWidget {
  final JoinRequestModel request;

  const _CancelRequestDialog({required this.request});

  @override
  State<_CancelRequestDialog> createState() => _CancelRequestDialogState();
}

class _CancelRequestDialogState extends State<_CancelRequestDialog> {
  final TextEditingController _reasonController = TextEditingController();

  @override
  void dispose() {
    _reasonController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Cancel booking request?'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Request ${widget.request.requestId} will be closed and both the '
            'student and the room owner will be notified. This action cannot '
            'be undone.',
          ),
          const SizedBox(height: AppSpacing.md),
          TextField(
            key: const ValueKey('admin-cancel-request-reason'),
            controller: _reasonController,
            maxLength: 300,
            maxLines: 3,
            textInputAction: TextInputAction.newline,
            decoration: const InputDecoration(
              labelText: 'Reason (optional)',
              hintText: 'Explain why the request is being cancelled',
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Keep request'),
        ),
        FilledButton(
          key: const ValueKey('confirm-cancel-booking-request'),
          onPressed: () => Navigator.of(
            context,
          ).pop((confirmed: true, reason: _reasonController.text.trim())),
          style: FilledButton.styleFrom(
            backgroundColor: Theme.of(context).colorScheme.error,
            foregroundColor: Theme.of(context).colorScheme.onError,
          ),
          child: const Text('Cancel request'),
        ),
      ],
    );
  }
}

class _AdminRequestCard extends ConsumerWidget {
  final JoinRequestModel request;
  final VoidCallback onOpenPayments;
  final VoidCallback onCancel;
  final bool isCancelling;
  final bool actionsDisabled;

  const _AdminRequestCard({
    required this.request,
    required this.onOpenPayments,
    required this.onCancel,
    required this.isCancelling,
    required this.actionsDisabled,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final details = ref
        .watch(bookingInteractionDetailsProvider(request.requestId))
        .valueOrNull;
    final studentName = details?.studentName.trim().isNotEmpty == true
        ? details!.studentName.trim()
        : request.studentName.trim().isNotEmpty
        ? request.studentName.trim()
        : request.studentId;
    final ownerName = details?.ownerName.trim().isNotEmpty == true
        ? details!.ownerName.trim()
        : request.ownerName.trim().isNotEmpty
        ? request.ownerName.trim()
        : request.ownerId;
    final roomTitle = details?.roomTitle.trim().isNotEmpty == true
        ? details!.roomTitle.trim()
        : request.roomTitle.trim().isNotEmpty
        ? request.roomTitle.trim()
        : request.roomId;
    final status = statusColors(context, joinRequestTone(request.status));

    return Card(
      margin: const EdgeInsets.only(bottom: AppSpacing.md),
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.md),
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
                      // `substring(0, 8)` threw a `RangeError` for a request
                      // id shorter than eight characters.
                      Text(
                        'Request #${request.requestId.length > 8 ? request.requestId.substring(0, 8) : request.requestId}',
                        style: theme.textTheme.titleMedium,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      Text(
                        'Room: $roomTitle • Student: $studentName • Owner: $ownerName',
                        style: theme.textTheme.bodySmall,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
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
                    color: status.container,
                    borderRadius: BorderRadius.circular(AppBorderRadius.full),
                  ),
                  child: Text(
                    request.status.label,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: status.onAccent,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.md),
            Divider(color: theme.colorScheme.outlineVariant),
            const SizedBox(height: AppSpacing.md),
            // The rent and the commission are in a `Wrap` — side by side in
            // a `Row` they did not fit on a narrow phone and the two
            // numbers ran into each other.
            Wrap(
              spacing: AppSpacing.xl,
              runSpacing: AppSpacing.sm,
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Monthly Rent', style: theme.textTheme.bodySmall),
                    Text(
                      AppFormatters.formatCurrency(request.monthlyRentAtJoin),
                      style: theme.textTheme.titleMedium,
                    ),
                  ],
                ),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Commission (${request.commissionPercentageAtJoin.toStringAsFixed(0)}%)',
                      style: theme.textTheme.bodySmall,
                    ),
                    Text(
                      AppFormatters.formatCurrency(request.commissionAmount),
                      style: theme.textTheme.titleMedium?.copyWith(
                        color: theme.colorScheme.primary,
                      ),
                    ),
                  ],
                ),
              ],
            ),
            if (request.rejectionReason != null) ...[
              const SizedBox(height: AppSpacing.md),
              Container(
                padding: const EdgeInsets.all(AppSpacing.sm),
                decoration: BoxDecoration(
                  color: Colors.red.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(AppBorderRadius.md),
                ),
                child: Row(
                  children: [
                    Icon(Icons.info_outline, size: 16, color: Colors.red),
                    const SizedBox(width: AppSpacing.sm),
                    Expanded(
                      child: Text(
                        'Rejection: ${request.rejectionReason}',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: Colors.red,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: AppSpacing.md),
            _buildReviewGuidance(theme),
            if (request.advancePaymentStatus == PaymentStatus.submitted) ...[
              const SizedBox(height: AppSpacing.md),
              SizedBox(
                width: 220,
                child: AppButton(
                  label: request.status == JoinRequestStatus.autoClosed
                      ? 'Payments → Review Payment'
                      : 'Payments → Verify Payment',
                  onPressed: onOpenPayments,
                  isFullWidth: true,
                  type: ButtonType.primary,
                ),
              ),
            ],
            if (request.canBeCancelled) ...[
              const SizedBox(height: AppSpacing.md),
              SizedBox(
                width: 220,
                child: AppButton(
                  key: ValueKey('cancel-booking-request-${request.requestId}'),
                  label: 'Cancel request',
                  icon: const Icon(Icons.cancel_outlined),
                  onPressed: actionsDisabled ? null : onCancel,
                  isLoading: isCancelling,
                  isFullWidth: true,
                  type: ButtonType.danger,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  /// Describes the request state without offering a second activation path.
  ///
  /// The only action that verifies a payment and activates a booking lives on
  /// the Payments screen.
  Widget _buildReviewGuidance(ThemeData theme) {
    late final IconData icon;
    late final Color color;
    late final String title;
    late final String message;

    final paymentVerified =
        request.advancePaid ||
        request.advancePaymentStatus == PaymentStatus.verified;

    if (request.status == JoinRequestStatus.cancelled &&
        (paymentVerified || request.platformCutTaken)) {
      icon = Icons.event_busy_outlined;
      color = Colors.teal;
      title = 'Booking ended — payment history retained';
      message =
          'This booking is no longer active. Payment and invoice history '
          'remain unchanged; no refund is implied.';
    } else if (request.status == JoinRequestStatus.autoClosed) {
      icon = Icons.event_busy_outlined;
      color = Colors.grey;
      final reason = request.autoCloseReason == 'roomTaken'
          ? 'another student paid for this room'
          : 'the platform fee was not paid within 24 hours';
      title = 'Request auto-closed';
      message = request.advancePaymentStatus == PaymentStatus.submitted
          ? 'This request was closed automatically because $reason. A payment '
                'was submitted before it closed — reject the payment from '
                'Payments instead of activating the booking.'
          : 'This request was closed automatically because $reason.';
    } else if (request.status == JoinRequestStatus.adminReviewed) {
      icon = Icons.task_alt;
      color = Colors.teal;
      title = 'Payment verified — booking activated';
      message =
          'The request is Admin Reviewed and the room is active for the '
          'student.';
    } else if (request.advancePaymentStatus == PaymentStatus.submitted) {
      icon = Icons.hourglass_top;
      color = Colors.blue;
      title = 'Payment submitted — awaiting verification';
      message =
          'Use Payments → Verify Payment. Verification activates the booking '
          'and moves the request to Admin Reviewed.';
    } else if (request.advancePaymentStatus == PaymentStatus.rejected) {
      icon = Icons.error_outline;
      color = Colors.red;
      if (request.status == JoinRequestStatus.ownerConfirmed) {
        title = 'Payment rejected — awaiting student confirmation';
        message =
            'The request was returned to the owner-confirmed state and is '
            'awaiting student confirmation before payment.';
      } else {
        title = 'Payment rejected — booking payable again';
        message =
            'The request was rolled back to a payable state and is awaiting '
            'another submission and verification.';
      }
    } else if (request.advancePaid ||
        request.advancePaymentStatus == PaymentStatus.verified) {
      icon = Icons.verified;
      color = Colors.green;
      title = 'Payment verified — awaiting booking activation';
      message =
          'This request is not Admin Reviewed yet, so it is not active. Use '
          'the Payments verification flow to keep the states consistent.';
    } else {
      switch (request.status) {
        case JoinRequestStatus.pending:
          icon = Icons.schedule;
          color = Colors.orange;
          title = 'Waiting for owner approval';
          message = 'The owner must approve the request before it can advance.';
          break;
        case JoinRequestStatus.ownerConfirmed:
          icon = Icons.check_circle_outline;
          color = Colors.green;
          title = 'Owner accepted — awaiting student confirmation';
          message =
              'The student must confirm next. The platform fee is not payable '
              'before that.';
          break;
        case JoinRequestStatus.studentConfirmed:
          icon = Icons.info_outline;
          color = Colors.blue;
          title = 'Student confirmed — awaiting platform fee';
          message =
              'Waiting for the platform fee to be submitted. Once submitted, '
              'verify it from Payments.';
          break;
        case JoinRequestStatus.adminReviewed:
          icon = Icons.task_alt;
          color = Colors.teal;
          title = 'Booking activated';
          message = 'The room is active for the student.';
          break;
        case JoinRequestStatus.rejected:
          icon = Icons.cancel_outlined;
          color = Colors.grey;
          title = 'Request rejected';
          message = 'This request is closed.';
          break;
        case JoinRequestStatus.cancelled:
          icon = Icons.cancel_outlined;
          color = Colors.grey;
          title = 'Request cancelled';
          message = 'This request is closed.';
          break;
        case JoinRequestStatus.autoClosed:
          icon = Icons.event_busy_outlined;
          color = Colors.grey;
          title = 'Request auto-closed';
          message = 'This request was closed automatically.';
          break;
      }
    }

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(AppSpacing.sm),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(AppBorderRadius.md),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 16, color: color),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: color,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 2),
                Text(message, style: theme.textTheme.bodySmall),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
