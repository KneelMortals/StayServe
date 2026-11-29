import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';

import '../../../../core/index.dart';
import '../../../../models/user_model.dart';
import '../../../../firebase/otp/otp_service.dart';
import '../../../auth/presentation/providers/auth_provider.dart';
import '../widgets/profile_picture_cropper.dart';

/// Lets the signed-in user change their name and profile picture and manage
/// their verified authentication methods.
///
/// The phone number and its verification flag are server-owned. They can
/// only be changed through Firebase Phone Auth. A phone-first account may
/// add a verified email later with StayServe's one-time email proof.
class EditProfileScreen extends ConsumerStatefulWidget {
  const EditProfileScreen({super.key});

  @override
  ConsumerState<EditProfileScreen> createState() => _EditProfileScreenState();
}

class _EditProfileScreenState extends ConsumerState<EditProfileScreen> {
  final _formKey = GlobalKey<FormState>();
  final _nameController = TextEditingController();
  final _imagePicker = ImagePicker();

  bool _isSaving = false;
  bool _isUploadingPicture = false;
  bool _prefilled = false;

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  /// Fills the fields with the current profile — once, as soon as the
  /// profile is available.
  void _prefill(UserModel profile) {
    if (_prefilled) return;
    _prefilled = true;
    _nameController.text = profile.name;
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;

    setState(() => _isSaving = true);
    try {
      await ref
          .read(authControllerProvider.notifier)
          .updateProfile(name: _nameController.text.trim());

      if (!mounted) return;
      context.showSuccessSnackBar('Profile updated');
      context.pop();
    } catch (error) {
      if (!mounted) return;
      context.showErrorSnackBar(readableAuthError(error));
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  /// Lets the user pick a profile picture from the gallery of the phone.
  ///
  /// The picture is cropped first, so the user chooses exactly what the
  /// other people of the app see. The cropped picture is uploaded by the
  /// server, which writes it into the trusted bucket and publishes its URL
  /// on the profile. The client cannot write the storage namespace directly.
  Future<void> _pickProfilePicture() async {
    if (_isUploadingPicture) return;

    XFile? picked;
    try {
      picked = await _imagePicker.pickImage(
        source: ImageSource.gallery,
        imageQuality: AppConstants.imageCompressionQuality,
        maxWidth: 2048,
      );
    } catch (error) {
      if (!mounted) return;
      context.showErrorSnackBar(
        'Could not open the gallery. Please check the photo permissions of '
        'your phone.',
      );
      return;
    }
    if (picked == null || !mounted) return;

    setState(() => _isUploadingPicture = true);
    try {
      final bytes = await picked.readAsBytes();
      if (!mounted) return;
      if (bytes.isEmpty) {
        context.showErrorSnackBar('The selected photo is empty.');
        return;
      }

      // The cropper returns the picture as a JPEG, or `null` when the user
      // cancelled it.
      final cropped = await Navigator.of(context).push<Uint8List>(
        MaterialPageRoute<Uint8List>(
          builder: (_) => ProfilePictureCropper(bytes: bytes),
        ),
      );
      if (cropped == null || !mounted) return;

      await ref
          .read(authControllerProvider.notifier)
          .uploadProfilePicture(cropped);
      if (!mounted) return;
      context.showSuccessSnackBar('Profile picture updated');
    } catch (error) {
      if (!mounted) return;
      context.showErrorSnackBar(readableAuthError(error));
    } finally {
      if (mounted) setState(() => _isUploadingPicture = false);
    }
  }

  /// Removes the profile picture of the signed-in account.
  Future<void> _removeProfilePicture() async {
    if (_isUploadingPicture) return;

    setState(() => _isUploadingPicture = true);
    try {
      await ref.read(authControllerProvider.notifier).removeProfilePicture();
      if (!mounted) return;
      context.showSuccessSnackBar('Profile picture removed');
    } catch (error) {
      if (!mounted) return;
      context.showErrorSnackBar(readableAuthError(error));
    } finally {
      if (mounted) setState(() => _isUploadingPicture = false);
    }
  }

  Future<void> _addVerifiedEmail() async {
    var enteredEmail = '';
    final email = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Add verified email'),
        content: TextFormField(
          autofocus: true,
          keyboardType: TextInputType.emailAddress,
          initialValue: enteredEmail,
          onChanged: (value) => enteredEmail = value.trim(),
          decoration: const InputDecoration(
            labelText: 'Email address',
            prefixIcon: Icon(Icons.email_outlined),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () {
              if (AppValidators.validateEmail(enteredEmail) != null) return;
              Navigator.of(dialogContext).pop(enteredEmail);
            },
            child: const Text('Continue'),
          ),
        ],
      ),
    );

    if (!mounted || email == null || email.trim().isEmpty) return;

    final challenge = await context.push<String>(
      Uri(
        path: '/verify-otp',
        queryParameters: {
          'channel': OtpChannel.email.name,
          'identifier': email.trim(),
        },
      ).toString(),
    );
    if (!mounted || challenge == null || challenge.isEmpty) return;

    try {
      await ref
          .read(authControllerProvider.notifier)
          .linkVerifiedEmail(email: email.trim(), challenge: challenge);
      if (!mounted) return;
      context.showSuccessSnackBar('Verified email added');
    } catch (error) {
      if (!mounted) return;
      context.showErrorSnackBar(readableAuthError(error));
    }
  }

  Future<void> _linkGoogle() async {
    try {
      await ref.read(authControllerProvider.notifier).linkGoogleProvider();
      if (!mounted) return;
      context.showSuccessSnackBar('Google account linked');
    } catch (error) {
      if (!mounted) return;
      context.showErrorSnackBar(readableAuthError(error));
    }
  }

  @override
  Widget build(BuildContext context) {
    final session = ref.watch(authSessionProvider).valueOrNull;
    final profile = session?.profile;
    final profileBusy = ref.watch(profileMutationBusyProvider);

    if (profile != null) _prefill(profile);

    // The Google account counts as linked when the server says so. The name
    // of the provider is never shown to the user.
    final googleLinked = profile?.authProviders.contains('google.com') == true;

    return Scaffold(
      appBar: AppBar(title: const Text('Edit Profile')),
      body: profile == null
          ? const Center(child: CircularProgressIndicator())
          : SingleChildScrollView(
              padding: const EdgeInsets.all(AppSpacing.md),
              child: Form(
                key: _formKey,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Center(
                      child: Column(
                        children: [
                          AppAvatar(
                            name: _nameController.text.trim().isEmpty
                                ? profile.name
                                : _nameController.text.trim(),
                            imageUrl: profile.profileImage,
                            radius: 50,
                          ),
                          const SizedBox(height: AppSpacing.sm),
                          Text(
                            profile.email.isEmpty
                                ? 'No email address yet'
                                : profile.email,
                            style: Theme.of(context).textTheme.bodyMedium,
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: AppSpacing.md),
                    // The picture is picked from the gallery of the phone and
                    // uploaded by the server. The stored object is deleted
                    // with the account and with the picture itself.
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton.icon(
                            onPressed: profileBusy || _isUploadingPicture
                                ? null
                                : _pickProfilePicture,
                            icon: _isUploadingPicture
                                ? const SizedBox(
                                    width: 16,
                                    height: 16,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                    ),
                                  )
                                : const Icon(Icons.photo_library_outlined),
                            label: Text(
                              profile.profileImage == null ||
                                      profile.profileImage!.isEmpty
                                  ? 'Choose from gallery'
                                  : 'Change picture',
                            ),
                          ),
                        ),
                        if (profile.profileImage != null &&
                            profile.profileImage!.isNotEmpty) ...[
                          const SizedBox(width: AppSpacing.sm),
                          IconButton(
                            tooltip: 'Remove picture',
                            onPressed: profileBusy || _isUploadingPicture
                                ? null
                                : _removeProfilePicture,
                            icon: const Icon(Icons.delete_outline),
                            color: Theme.of(context).colorScheme.error,
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: AppSpacing.lg),
                    AppTextField(
                      label: 'Full name',
                      hint: 'Your name',
                      controller: _nameController,
                      validator: AppValidators.validateName,
                      prefixIcon: const Icon(Icons.person_outline),
                      enabled: !profileBusy,
                      onChanged: (_) => setState(() {}),
                      maxLength: AppValidators.maxNameLength,
                    ),
                    const SizedBox(height: AppSpacing.lg),
                    // The sign-in details are written in the words of the
                    // product. The service which confirmed an address is
                    // never named in the interface.
                    Text(
                      'Sign-in details',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    const SizedBox(height: AppSpacing.sm),
                    Card(
                      child: ListTile(
                        leading: Icon(
                          profile.phoneVerified
                              ? Icons.verified
                              : Icons.phone_outlined,
                          color: profile.phoneVerified
                              ? Theme.of(context).colorScheme.primary
                              : Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                        title: Text(
                          profile.phone?.isNotEmpty == true
                              ? profile.phone!
                              : 'No verified phone number',
                        ),
                        subtitle: Text(
                          profile.phoneVerified
                              ? 'Your phone number is confirmed'
                              : 'Confirm your phone number to use the services',
                        ),
                        trailing: profile.phoneVerified
                            ? null
                            : TextButton(
                                onPressed: profileBusy
                                    ? null
                                    : () => context.go('/verify-phone'),
                                child: const Text('Verify'),
                              ),
                      ),
                    ),
                    const SizedBox(height: AppSpacing.sm),
                    Card(
                      child: ListTile(
                        leading: Icon(
                          profile.emailVerified
                              ? Icons.verified
                              : Icons.email_outlined,
                          color: profile.emailVerified
                              ? Theme.of(context).colorScheme.primary
                              : Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                        title: Text(
                          profile.email.isEmpty
                              ? 'No email address'
                              : profile.email,
                        ),
                        subtitle: Text(
                          profile.emailVerified
                              ? 'Your email address is confirmed'
                              : 'You can add an email address later',
                        ),
                        trailing: profile.emailVerified
                            ? null
                            : TextButton(
                                onPressed: profileBusy
                                    ? null
                                    : _addVerifiedEmail,
                                child: const Text('Add'),
                              ),
                      ),
                    ),
                    const SizedBox(height: AppSpacing.sm),
                    // The sign-in methods are shown in the words of the
                    // product. The name of the service which verified them
                    // is not part of the interface.
                    Card(
                      child: ListTile(
                        leading: Icon(
                          googleLinked ? Icons.verified : Icons.g_mobiledata,
                          color: googleLinked
                              ? Theme.of(context).colorScheme.primary
                              : Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                        title: const Text('Google account'),
                        subtitle: Text(
                          googleLinked
                              ? 'Linked — sign in faster with Google'
                              : 'Not linked — sign in faster with Google',
                        ),
                        trailing: googleLinked
                            ? null
                            : TextButton(
                                onPressed: profileBusy ? null : _linkGoogle,
                                child: const Text('Link'),
                              ),
                      ),
                    ),
                    const SizedBox(height: AppSpacing.lg),
                    AppButton(
                      label: 'Save changes',
                      isLoading: _isSaving || profileBusy,
                      onPressed: _isSaving || profileBusy ? null : _save,
                      type: ButtonType.primary,
                    ),
                  ],
                ),
              ),
            ),
    );
  }
}
