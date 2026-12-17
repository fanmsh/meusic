import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/auth/google_auth_service.dart';
import '../../data/models/settings_models.dart';
import '../../providers/auth_providers.dart';
import '../../providers/core_providers.dart';

Future<bool> editGoogleClientId(BuildContext context, WidgetRef ref) async {
  final current = ref.read(settingsProvider).googleServerClientId;
  final value = await showDialog<String>(
    context: context,
    builder: (_) => _ClientIdDialog(current),
  );
  if (!context.mounted || value == null) return false;
  ref
      .read(settingsProvider.notifier)
      .update((settings) => settings.copyWith(googleServerClientId: value));
  return value.trim().isNotEmpty;
}

Future<void> signInWithGoogle(BuildContext context, WidgetRef ref) async {
  await ref.read(settingsProvider.notifier).hydrated;
  if (!context.mounted) return;
  if (ref.read(settingsProvider).googleServerClientId.trim().isEmpty &&
      !await editGoogleClientId(context, ref)) {
    return;
  }
  if (context.mounted) await ref.read(googleAuthProvider.notifier).signIn();
}

Future<void> confirmGoogleSignOut(BuildContext context, WidgetRef ref) async {
  final confirm = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Sign out of Google?'),
      content: const Text(
        'Local playlists and downloaded tracks will stay in your library.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, true),
          child: const Text('Sign Out'),
        ),
      ],
    ),
  );
  if (context.mounted && confirm == true) {
    await ref.read(googleAuthProvider.notifier).signOut();
  }
}

class GoogleAccountAvatar extends StatelessWidget {
  const GoogleAccountAvatar(this.profile, {super.key});
  final GoogleAccountProfile profile;

  @override
  Widget build(BuildContext context) {
    final name = profile.displayName?.trim() ?? '';
    final initial =
        (name.isEmpty ? profile.email : name).characters.firstOrNull;
    final url = Uri.tryParse(profile.photoUrl ?? '');
    final photo = url != null && url.scheme == 'https' && url.host.isNotEmpty
        ? NetworkImage(url.toString())
        : null;
    return CircleAvatar(
      foregroundImage: photo,
      onForegroundImageError: photo == null ? null : (_, _) {},
      child: Text(initial?.toUpperCase() ?? '?'),
    );
  }
}

class GoogleSignInPrompt extends ConsumerWidget {
  const GoogleSignInPrompt(this.message, {super.key, required this.retry});
  final String message;
  final VoidCallback retry;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final auth = ref.watch(googleAuthProvider);
    final busy = auth.status == GoogleAuthStatus.signingIn;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(message),
          if (auth.error case final error?) Text(error),
          Wrap(
            spacing: 8,
            children: [
              FilledButton.icon(
                onPressed: busy ? null : () => signInWithGoogle(context, ref),
                icon: const Icon(Icons.login_rounded),
                label: Text(busy ? 'Signing in…' : 'Sign in with Google'),
              ),
              TextButton(
                onPressed: busy ? null : retry,
                child: const Text('Retry'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _ClientIdDialog extends StatefulWidget {
  const _ClientIdDialog(this.current);
  final String current;

  @override
  State<_ClientIdDialog> createState() => _ClientIdDialogState();
}

class _ClientIdDialogState extends State<_ClientIdDialog> {
  late final _input = TextEditingController(text: widget.current);
  String? _error;

  void _save() {
    final value = _input.text.trim();
    if (!RegExp(r'^[A-Za-z0-9_-]+\.apps\.googleusercontent\.com$')
        .hasMatch(value)) {
      setState(() => _error = 'Enter a Google Web OAuth Client ID.');
      return;
    }
    Navigator.pop(context, value);
  }

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Google Web Client ID'),
    scrollable: true,
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'In the same Google Cloud project:\n\n'
          '1. Enable YouTube Data API v3.\n'
          '2. Add an Android OAuth client for com.meusic.app and the signing certificate’s SHA-1.\n'
          '3. Create a Web OAuth client and paste its Client ID below.',
        ),
        const SizedBox(height: 16),
        TextField(
          controller: _input,
          keyboardType: TextInputType.url,
          onSubmitted: (_) => _save(),
          decoration: InputDecoration(
            labelText: 'Web OAuth Client ID',
            hintText: '…apps.googleusercontent.com',
            errorText: _error,
          ),
        ),
        if (MeusicSettings.defaultGoogleServerClientId.isNotEmpty)
          const Padding(
            padding: EdgeInsets.only(top: 8),
            child: Text(
              'Clear restores the Web Client ID supplied with this build.',
            ),
          ),
      ],
    ),
    actions: [
      TextButton(
        onPressed: widget.current.isEmpty
            ? null
            : () => Navigator.pop(
                context,
                MeusicSettings.defaultGoogleServerClientId,
              ),
        child: const Text('Clear'),
      ),
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(onPressed: _save, child: const Text('Save')),
    ],
  );
}
