import 'package:intl/intl.dart';

class AppValidators {
  /// The longest name a profile may carry.
  ///
  /// The server enforces the same limit, so a modified client cannot write a
  /// name which the app is not able to display.
  static const int maxNameLength = 80;

  static String? validateRequired(String? value, String fieldName) {
    if (value == null || value.trim().isEmpty) {
      return '$fieldName is required';
    }
    return null;
  }

  /// The name of a person: it has to be there and it has to fit.
  static String? validateName(String? value) {
    final required = validateRequired(value, 'Name');
    if (required != null) return required;
    if (value!.trim().length > maxNameLength) {
      return 'Name must be $maxNameLength characters or fewer';
    }
    return null;
  }

  static String? validateEmail(String? value) {
    if (value == null || value.trim().isEmpty) {
      return 'Email is required';
    }
    final emailRegex = RegExp(r'^[\w-\.]+@([\w-]+\.)+[\w-]{2,4}$');
    if (!emailRegex.hasMatch(value.trim())) {
      return 'Enter a valid email address';
    }
    return null;
  }

  static String? validatePassword(String? value) {
    if (value == null || value.isEmpty) {
      return 'Password is required';
    }
    if (value.length < 6) {
      return 'Password must be at least 6 characters';
    }
    return null;
  }

  static String? validateConfirmPassword(String? value, String password) {
    if (value == null || value.isEmpty) {
      return 'Please confirm your password';
    }
    if (value != password) {
      return 'Passwords do not match';
    }
    return null;
  }

  /// Phone numbers are optional.
  ///
  /// The phone number is only used as contact information — it is not
  /// verified with an OTP (SMS costs money), so an account can perfectly
  /// well be created without one. When a number is supplied it still has to
  /// look like a real number.
  static String? validatePhone(String? value) {
    if (value == null || value.trim().isEmpty) {
      return null; // Optional
    }
    final phoneRegex = RegExp(r'^[+]?[0-9]{10,15}$');
    if (!phoneRegex.hasMatch(value.trim())) {
      return 'Enter a valid phone number';
    }
    return null;
  }

  static String? validateMinValue(String? value, double min, String fieldName) {
    if (value == null || value.trim().isEmpty) {
      return '$fieldName is required';
    }
    final numValue = double.tryParse(value);
    if (numValue == null) {
      return 'Enter a valid number';
    }
    // `NaN`, `Infinity` and `1e999` are *parsed* by Dart — and they pass
    // every comparison (`NaN < 1000` is false, so the minimum is never
    // violated). A listing with a rent of `NaN` would break the platform
    // fee and every amount shown for it, so they are refused here.
    if (!numValue.isFinite) {
      return 'Enter a valid number';
    }
    if (numValue < min) {
      return '$fieldName must be at least $min';
    }
    return null;
  }

  static String? validateMaxValue(String? value, double max, String fieldName) {
    if (value == null || value.trim().isEmpty) {
      return '$fieldName is required';
    }
    final numValue = double.tryParse(value);
    if (numValue == null) {
      return 'Enter a valid number';
    }
    if (!numValue.isFinite) {
      return 'Enter a valid number';
    }
    if (numValue > max) {
      return '$fieldName cannot exceed $max';
    }
    return null;
  }
}

class AppFormatters {
  static String formatCurrency(double amount, {String symbol = '₹'}) {
    final formatter = NumberFormat.currency(
      locale: 'en_IN',
      symbol: symbol,
      decimalDigits: 0,
    );
    return formatter.format(amount);
  }

  static String formatCurrencyWithDecimals(
    double amount, {
    String symbol = '₹',
  }) {
    final formatter = NumberFormat.currency(
      locale: 'en_IN',
      symbol: symbol,
      decimalDigits: 2,
    );
    return formatter.format(amount);
  }

  static String formatDate(DateTime date, {String pattern = 'dd MMM yyyy'}) {
    return DateFormat(pattern).format(date);
  }

  static String formatDateTime(
    DateTime date, {
    String pattern = 'dd MMM yyyy, hh:mm a',
  }) {
    return DateFormat(pattern).format(date);
  }

  static String formatRelativeTime(DateTime date) {
    final now = DateTime.now();
    final difference = now.difference(date);

    if (difference.inDays > 365) {
      return '${(difference.inDays / 365).floor()}y ago';
    } else if (difference.inDays > 30) {
      return '${(difference.inDays / 30).floor()}mo ago';
    } else if (difference.inDays > 0) {
      return '${difference.inDays}d ago';
    } else if (difference.inHours > 0) {
      return '${difference.inHours}h ago';
    } else if (difference.inMinutes > 0) {
      return '${difference.inMinutes}m ago';
    } else {
      return 'Just now';
    }
  }
}

class AppHelpers {
  /// The initials of a name, e.g. `Shaurya Rai` -> `SR`.
  ///
  /// The old implementation did `name.substring(0, 1)` on an empty (or
  /// whitespace-only) name, which threw a `RangeError` and took the whole
  /// avatar widget down.
  static String getInitials(String name) {
    final parts = name
        .trim()
        .split(RegExp(r'\s+'))
        .where((part) => part.isNotEmpty)
        .toList();
    if (parts.isEmpty) return '?';
    if (parts.length == 1) return parts.first.substring(0, 1).toUpperCase();
    return '${parts[0].substring(0, 1)}${parts[1].substring(0, 1)}'
        .toUpperCase();
  }

  static String maskEmail(String email) {
    final trimmed = email.trim();
    final parts = trimmed.split('@');
    if (parts.length != 2 || parts[0].isEmpty || parts[1].isEmpty) {
      return '***';
    }
    final name = parts[0];
    if (name.length == 1) return '*@${parts[1]}';
    return '${name[0]}${'*' * (name.length - 1)}@${parts[1]}';
  }
}
