import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/auth/google_auth_service.dart';
import '../../providers/auth_providers.dart';

Future<void> signInWithGoogle(BuildContext context, WidgetRef ref) => ref
    .read(googleAuthProvider.notifier)
    .signIn(isDark: Theme.of(context).brightness == Brightness.dark);

Future<void> switchYouTubeChannel(BuildContext context, WidgetRef ref) => ref
    .read(googleAuthProvider.notifier)
    .switchChannel(isDark: Theme.of(context).brightness == Brightness.dark);

Future<void> confirmGoogleSignOut(BuildContext context, WidgetRef ref) async {
  final confirm = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Sign out of YouTube Music?'),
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
    final label = name.isEmpty ? profile.email : name;
    final initial = label.isEmpty ? '?' : label.characters.first.toUpperCase();
    final url = Uri.tryParse(profile.photoUrl ?? '');
    final photo = url != null && url.scheme == 'https' && url.host.isNotEmpty
        ? NetworkImage(url.toString())
        : null;
    return CircleAvatar(
      foregroundImage: photo,
      onForegroundImageError: photo == null ? null : (_, _) {},
      child: Text(initial),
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
                label: Text(busy ? 'Signing in…' : 'Sign in to YouTube Music'),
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
