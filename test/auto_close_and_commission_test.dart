import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:stayserve/core/constants/enums.dart';
import 'package:stayserve/core/theme/status_colors.dart';
import 'package:stayserve/core/utils/commission.dart';
import 'package:stayserve/features/admin/presentation/providers/admin_providers.dart';
import 'package:stayserve/firebase/admin/admin_repository.dart';
import 'package:stayserve/firebase/settings/platform_settings.dart';
import 'package:stayserve/models/join_request_model.dart';
import 'package:stayserve/models/payment_model.dart';

import 'support/audit_fakes.dart';

void main() {
  group('commission rounding mirrors the server', () {
    test('rounds to the nearest rupee instead of truncating', () {
      expect(roundedCommissionAmount(9999, 30), 3000);
      expect(roundedCommissionAmount(9999, 10), 1000);
      expect(roundedCommissionAmount(5000, 33.333), 1667);
      expect(roundedCommissionAmount(1001, 10), 100);
      expect(roundedCommissionAmount(0, 30), 0);
      expect(roundedCommissionAmount(12000, 30), 3600);
    });

    test('JoinRequestModel.commissionAmount uses the rounded amount', () {
      final request = JoinRequestModel(
        requestId: 'JRQ-ROUND',
        roomId: 'room-1',
        studentId: 'student-1',
        ownerId: 'owner-1',
        status: JoinRequestStatus.studentConfirmed,
        createdAt: DateTime(2026, 1, 1),
        updatedAt: DateTime(2026, 1, 1),
        monthlyRentAtJoin: 9999,
        commissionPercentageAtJoin: 30,
      );

      // 9999 * 30 / 100 = 2999.7 -> 3000, not 2999.
      expect(request.commissionAmount, 3000);
    });
  });

  group('auto-closed join requests', () {
    JoinRequestModel autoClosed({
      String reason = 'timeout',
      PaymentStatus? paymentStatus,
    }) {
      final closedAt = DateTime(2026, 2, 3, 4, 5);
      return JoinRequestModel.fromJson({
        'requestId': 'JRQ-AUTO',
        'roomId': 'room-1',
        'studentId': 'student-1',
        'ownerId': 'owner-1',
        'status': 'autoClosed',
        'createdAt': DateTime(2026, 1, 1),
        'updatedAt': closedAt,
        'autoClosedAt': closedAt,
        'autoCloseReason': reason,
        'monthlyRentAtJoin': 9999,
        'commissionPercentageAtJoin': 30,
        'advancePaymentStatus': paymentStatus?.value,
      });
    }

    test('parses the status, timestamp and reason', () {
      final closedAt = DateTime(2026, 2, 3, 4, 5);
      final request = autoClosed();

      expect(request.status, JoinRequestStatus.autoClosed);
      expect(request.status.label, 'Auto-closed');
      expect(request.isAutoClosed, isTrue);
      expect(request.isClosed, isTrue);
      expect(request.isCancelled, isFalse);
      expect(request.isRejected, isFalse);
      expect(request.isOwnerAccepted, isFalse);
      expect(request.canBeCancelled, isFalse);
      expect(request.canStudentCancel, isFalse);
      expect(request.autoClosedAt, closedAt);
      expect(request.autoCloseReason, 'timeout');
      expect(request.autoClosedForRoomTaken, isFalse);
    });

    test('distinguishes roomTaken from timeout', () {
      expect(autoClosed(reason: 'roomTaken').autoClosedForRoomTaken, isTrue);
      expect(autoClosed(reason: 'timeout').autoClosedForRoomTaken, isFalse);
    });

    test('uses the neutral status tone', () {
      expect(joinRequestTone(JoinRequestStatus.autoClosed), StatusTone.neutral);
    });

    test('serializes and copies the auto-close fields', () {
      final request = autoClosed();
      final json = request.toJson();

      expect(json['status'], 'autoClosed');
      expect(
        (json['autoClosedAt'] as Timestamp).toDate(),
        request.autoClosedAt,
      );
      expect(json['autoCloseReason'], 'timeout');

      final copied = request.copyWith(
        autoCloseReason: 'roomTaken',
        autoClosedAt: DateTime(2026, 2, 4),
      );
      expect(copied.autoCloseReason, 'roomTaken');
      expect(copied.autoClosedAt, DateTime(2026, 2, 4));
      expect(copied.status, JoinRequestStatus.autoClosed);
      expect(copied.monthlyRentAtJoin, 9999);
    });

    test('a timeout request stays closed even with a payment status', () {
      for (final status in PaymentStatus.values) {
        final request = autoClosed(paymentStatus: status);
        expect(request.canBeCancelled, isFalse);
        expect(request.canStudentCancel, isFalse);
        expect(request.isClosed, isTrue);
      }
    });
  });

  group('payment payer and waiver', () {
    Map<String, dynamic> json({
      String method = 'upi',
      String reference = '425781234567',
      String? payer,
    }) {
      return {
        'requestId': 'JRQ-1',
        'studentId': 'student-1',
        'ownerId': 'owner-1',
        'roomId': 'room-1',
        'amount': 3600,
        'feePercentage': 30,
        'reference': reference,
        'method': method,
        if (payer != null) 'payer': payer,
        'payeeVpa': 'stayserve@upi',
        'status': 'submitted',
        'submittedAt': Timestamp.fromDate(DateTime(2026, 1, 1)),
      };
    }

    test('parses, serializes and defaults the payer field', () {
      final owner = PaymentModel.fromJson(json(payer: 'owner'), 'PAY-1');
      expect(owner.payer, 'owner');
      expect(owner.isWaived, isFalse);
      expect(owner.toJson()['payer'], 'owner');

      final student = PaymentModel.fromJson(json(payer: 'student'), 'PAY-2');
      expect(student.payer, 'student');
      expect(student.isWaived, isFalse);

      final legacy = PaymentModel.fromJson(json(), 'PAY-3');
      expect(legacy.payer, isEmpty);
      expect(legacy.toJson()['payer'], '');

      final constructed = PaymentModel(
        paymentId: 'PAY-4',
        requestId: 'JRQ-1',
        studentId: 'student-1',
        ownerId: 'owner-1',
        roomId: 'room-1',
        amount: 100,
        feePercentage: 10,
        reference: 'REF1234',
        method: 'upi',
        payeeVpa: 'stayserve@upi',
        status: PaymentStatus.submitted,
        submittedAt: _fixedDate,
      );
      expect(constructed.payer, isEmpty);
      expect(constructed.isWaived, isFalse);
    });

    test('detects a waived fee from method or reference', () {
      final waived = PaymentModel.fromJson(
        json(method: 'waived', reference: 'waived', payer: 'none'),
        'PAY-WAIVED',
      );
      expect(waived.isWaived, isTrue);
      expect(waived.payer, 'none');

      final waivedByReference = PaymentModel.fromJson(
        json(method: 'upi', reference: 'waived'),
        'PAY-WAIVED-REF',
      );
      expect(waivedByReference.isWaived, isTrue);
    });
  });

  group('platform settings fee payer', () {
    test('parses a valid payer and keeps 0% commission', () {
      final settings = PlatformSettings.fromJson({
        'commissionPercentage': 12.5,
        'feePayer': 'student',
      });
      expect(settings.feePercentage, 12.5);
      expect(settings.feePayer, 'student');
      expect(settings.ownerPays, isFalse);

      final free = PlatformSettings.fromJson({
        'commissionPercentage': 0,
        'feePayer': 'owner',
      });
      expect(free.feePercentage, 0);
      expect(free.feePayer, 'owner');
      expect(free.ownerPays, isTrue);
    });

    test('invalid or missing payer falls back to owner', () {
      for (final raw in <Object?>[
        null,
        12,
        'admin',
        '',
        ['owner'],
      ]) {
        final settings = PlatformSettings.fromJson({
          'commissionPercentage': 30,
          'feePayer': raw,
        });
        expect(settings.feePayer, 'owner', reason: 'for $raw');
        expect(settings.ownerPays, isTrue);
      }
      expect(PlatformSettings.fallback.feePayer, 'owner');
      expect(PlatformSettings.fallback.ownerPays, isTrue);
      // Existing constructor callers still compile and default to the owner.
      const legacy = PlatformSettings(feePercentage: 45);
      expect(legacy.feePayer, 'owner');
      expect(legacy.ownerPays, isTrue);
    });

    test('admin changes invalidate the shared platform settings', () async {
      var loads = 0;
      final container = ProviderContainer(
        overrides: [
          adminRepositoryProvider.overrideWithValue(FakeAdminRepository()),
          platformSettingsProvider.overrideWith((ref) async {
            loads++;
            return const PlatformSettings(feePercentage: 30, feePayer: 'owner');
          }),
        ],
      );
      addTearDown(container.dispose);

      await container.read(platformSettingsProvider.future);
      expect(loads, 1);

      final controller = container.read(adminControllerProvider.notifier);
      expect(await controller.updateCommissionPercentage(40), isNull);
      await container.read(platformSettingsProvider.future);
      expect(loads, 2);

      expect(await controller.setFeePayer('student'), isNull);
      await container.read(platformSettingsProvider.future);
      expect(loads, 3);
    });
  });
}

final DateTime _fixedDate = DateTime(2026, 1, 1);
