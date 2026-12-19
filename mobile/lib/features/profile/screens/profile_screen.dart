import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../core/constants/app_colors.dart';
import '../../../core/localization/app_localizations.dart';
import '../../../core/localization/locale_provider.dart';
import '../../../core/utils/file_utils.dart';
import '../../auth/providers/auth_provider.dart';
import '../../documents/providers/document_provider.dart';
import '../../ai_assistant/providers/ai_assistant_provider.dart';
import '../../payments/providers/payment_provider.dart';
import '../../subscription/providers/subscription_provider.dart';
import '../../subscription/screens/compare_plans_screen.dart';
import '../../subscription/screens/manage_subscription_screen.dart';
import '../../subscription/screens/upgrade_to_pro_screen.dart';
import '../../payments/presentation/screens/payment_history_screen.dart';
import '../models/user_profile_model.dart';
import '../services/profile_api_service.dart';
import 'account_security_screen.dart';
import 'account_settings_screen.dart';
import 'active_sessions_screen.dart';
import 'edit_profile_screen.dart';
import 'server_config_dialog.dart';
import 'signatures_management_sheet.dart';
import 'team_management_sheet.dart';
import 'workflows_management_sheet.dart';

class ProfileScreen extends StatefulWidget {
  final bool autoFetch;
  final Future<UserProfileModel> Function()? profileFetcher;

  const ProfileScreen({
    super.key,
    this.autoFetch = true,
    this.profileFetcher,
  });

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  UserProfileModel? _profile;
  bool _isLoading = false;
  bool _isSavingPrefs = false;
  String? _loadError;
  bool _pushNotifications = true;
  bool _emailNotifications = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && widget.autoFetch) {
        _loadProfile();
      }
    });
  }

  Future<void> _loadProfile({bool showError = false}) async {
    final authProvider = context.read<AuthProvider>();
    if (widget.profileFetcher == null && !authProvider.isAuthenticated) {
      return;
    }

    if (mounted) {
      setState(() {
        _isLoading = true;
        if (showError) _loadError = null;
      });
    }

    try {
      final fetched = widget.profileFetcher != null
          ? await widget.profileFetcher!()
          : await ProfileApiService.getProfile();
      if (widget.profileFetcher == null) {
        await authProvider.refreshProfile();
      }
      if (!mounted) return;
      final prefs = fetched.preferences;
      final notifPrefs = prefs['notifications'];
      setState(() {
        _profile = fetched;
        if (notifPrefs is Map) {
          _pushNotifications = notifPrefs['push'] != false;
          _emailNotifications = notifPrefs['email'] == true;
        }
        _loadError = null;
        _isLoading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isLoading = false;
        if (showError) {
          _loadError = 'Unable to sync latest profile details.';
        }
      });
    }
  }

  Future<void> _updateNotificationPreference({
    bool? push,
    bool? email,
  }) async {
    final nextPush = push ?? _pushNotifications;
    final nextEmail = email ?? _emailNotifications;
    final prevPush = _pushNotifications;
    final prevEmail = _emailNotifications;

    setState(() {
      _pushNotifications = nextPush;
      _emailNotifications = nextEmail;
      _isSavingPrefs = true;
    });

    try {
      final currentPrefs = Map<String, dynamic>.from(_profile?.preferences ?? {});
      currentPrefs['notifications'] = {
        'push': nextPush,
        'email': nextEmail,
      };
      final updated = await ProfileApiService.updateProfile(
        preferences: currentPrefs,
      );
      if (!mounted) return;
      setState(() {
        _profile = updated;
        _isSavingPrefs = false;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Notification preferences updated.'),
          backgroundColor: AppColors.success,
          behavior: SnackBarBehavior.floating,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _pushNotifications = prevPush;
        _emailNotifications = prevEmail;
        _isSavingPrefs = false;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Failed to update preferences: $e'),
          backgroundColor: AppColors.error,
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  String _formatDate(DateTime? dt) {
    if (dt == null) return 'Not available';
    final local = dt.toLocal();
    final month = local.month.toString().padLeft(2, '0');
    final day = local.day.toString().padLeft(2, '0');
    return '${local.year}-$month-$day';
  }

  void _confirmLogout(BuildContext context) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Row(
          children: [
            const Icon(Icons.logout_rounded, color: AppColors.error),
            const SizedBox(width: 10),
            Text(context.l10n.signOutConfirmTitle),
          ],
        ),
        content: Text(
          context.l10n.signOutConfirmMessage,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text(context.l10n.cancel),
          ),
          ElevatedButton(
            onPressed: () async {
              Navigator.of(ctx).pop();
              final docProvider = context.read<DocumentProvider>();
              final subProvider = context.read<SubscriptionProvider>();
              final aiProvider = context.read<AiAssistantProvider>();
              final paymentProvider = context.read<PaymentProvider>();

              await context.read<AuthProvider>().logout();

              docProvider.clear();
              subProvider.clear();
              aiProvider.clear();
              paymentProvider.clear();

              if (context.mounted) {
                Navigator.of(context)
                    .pushNamedAndRemoveUntil('/login', (route) => false);
              }
            },
            style: ElevatedButton.styleFrom(backgroundColor: AppColors.error),
            child: Text(context.l10n.signOut),
          ),
        ],
      ),
    );
  }

  void _showStorageAllocationDetails(
    BuildContext context,
    DocumentProvider docProvider,
  ) {
    final vaultBytes = docProvider.actualVaultUsageBytes;
    final quotaBytes = docProvider.localVaultQuotaBytes;
    final remainingBytes = docProvider.localVaultRemainingBytes;
    final progress = quotaBytes > 0
        ? (vaultBytes / quotaBytes).clamp(0.005, 1.0)
        : 0.005;
    final pdfCount = docProvider.pdfDocumentCount;
    final wordCount = docProvider.wordDocumentCount;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: AppColors.primary.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: const Icon(
                      Icons.inventory_2_rounded,
                      color: AppColors.primary,
                      size: 24,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Text(
                    context.l10n.localVaultAllocation,
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                      color: AppColors.textColor(context),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Text(
                '${FileUtils.formatBytes(vaultBytes)} ${context.l10n.ofQuotaText(FileUtils.formatBytes(vaultBytes), FileUtils.formatBytes(quotaBytes, 0))} ${context.l10n.localVaultQuota}',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: AppColors.textColor(context),
                ),
              ),
              const SizedBox(height: 8),
              ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: LinearProgressIndicator(
                  value: progress,
                  minHeight: 8,
                  backgroundColor: AppColors.borderSubtle,
                  valueColor: const AlwaysStoppedAnimation<Color>(
                    AppColors.primary,
                  ),
                ),
              ),
              const SizedBox(height: 16),
              _buildDetailRow(context, context.l10n.usedByVertexDocs, FileUtils.formatBytes(vaultBytes)),
              const SizedBox(height: 6),
              _buildDetailRow(context, context.l10n.remainingLocalQuota, FileUtils.formatBytes(remainingBytes)),
              const SizedBox(height: 6),
              _buildDetailRow(context, context.l10n.localVaultQuota, '${FileUtils.formatBytes(quotaBytes, 0)} (100 MiB)'),
              const SizedBox(height: 6),
              _buildDetailRow(context, context.l10n.pdfDocuments, context.l10n.pdfCountLabel(pdfCount)),
              const SizedBox(height: 6),
              _buildDetailRow(context, context.l10n.wordDocumentsAndDrafts, context.l10n.wordCountLabel(wordCount)),
              const SizedBox(height: 6),
              _buildDetailRow(context, context.l10n.storageLocation, context.l10n.storageLocationSandbox),
              const SizedBox(height: 20),
              ElevatedButton(
                onPressed: () => Navigator.of(ctx).pop(),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.primary,
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  padding: const EdgeInsets.symmetric(vertical: 14),
                ),
                child: Text(context.l10n.close),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _showSecurityStatusDetails(BuildContext context) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: AppColors.success.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: const Icon(
                      Icons.shield_rounded,
                      color: AppColors.success,
                      size: 24,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Text(
                    context.l10n.cryptographicSecurityStatus,
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                      color: AppColors.textColor(context),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              _buildDetailRow(context, context.l10n.transportSecurity, context.l10n.transportSecurityVal),
              const SizedBox(height: 6),
              _buildDetailRow(context, context.l10n.authenticationLabel, context.l10n.authenticationVal),
              const SizedBox(height: 6),
              _buildDetailRow(context, context.l10n.tokenStorage, context.l10n.tokenStorageVal),
              const SizedBox(height: 6),
              _buildDetailRow(context, context.l10n.localStorageLabel, context.l10n.localStorageVal),
              const SizedBox(height: 6),
              _buildDetailRow(context, context.l10n.databasePrinciple, context.l10n.databasePrincipleVal),
              const SizedBox(height: 20),
              ElevatedButton(
                onPressed: () => Navigator.of(ctx).pop(),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.primary,
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  padding: const EdgeInsets.symmetric(vertical: 14),
                ),
                child: Text(context.l10n.close),
              ),
            ],
          ),
        ),
      ),
    );
  }

  static Widget _buildDetailRow(BuildContext context, String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2.0),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            flex: 4,
            child: Text(
              label,
              style: TextStyle(fontSize: 12, color: AppColors.textSecondaryColor(context)),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            flex: 5,
            child: Text(
              value,
              textAlign: TextAlign.end,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: AppColors.textColor(context),
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final authProvider = context.watch<AuthProvider>();
    final docProvider = context.watch<DocumentProvider>();
    LocaleProvider? localeProvider;
    try {
      localeProvider = Provider.of<LocaleProvider>(context);
    } catch (_) {
      localeProvider = null;
    }

    final user = authProvider.currentUser;
    final effectiveName = (_profile?.fullName?.trim().isNotEmpty == true)
        ? _profile!.fullName!.trim()
        : ((user?.displayName != null && user!.displayName.trim().isNotEmpty)
              ? user.displayName
              : context.l10n.valuedUser);
    final effectiveEmail = (_profile?.email.isNotEmpty == true)
        ? _profile!.email
        : (user?.email ?? '');
    final effectiveUserId = (_profile?.id.isNotEmpty == true)
        ? _profile!.id
        : (user?.id ?? 'N/A');
    final effectiveRole = user?.role ?? _profile?.role ?? 'USER';
    final createdAt = _profile?.createdAt ?? user?.createdAt;
    final avatarUrl = _profile?.avatarUrl;
    final isPro = _profile?.hasCloudAccess == true || user?.hasCloudAccess == true;

    return Scaffold(
      backgroundColor: AppColors.backgroundColor(context),
      appBar: AppBar(
        title: Text(context.l10n.profileSettings),
        actions: [
          IconButton(
            tooltip: 'Refresh Profile',
            icon: const Icon(Icons.refresh_rounded, size: 20),
            onPressed: _isLoading ? null : () => _loadProfile(showError: true),
          ),
          IconButton(
            tooltip: context.l10n.serverConnectivitySettings,
            icon: const Icon(Icons.dns_rounded, size: 20),
            onPressed: () => ServerConfigDialog.show(context),
          ),
        ],
      ),
      body: RefreshIndicator(
        color: AppColors.primary,
        onRefresh: () => _loadProfile(showError: true),
        child: ListView(
          padding: const EdgeInsets.symmetric(horizontal: 20.0, vertical: 16.0),
          children: [
            if (_isLoading) ...[
              const LinearProgressIndicator(minHeight: 2.5),
              const SizedBox(height: 12),
            ],
            if (_loadError != null) ...[
              Container(
                margin: const EdgeInsets.only(bottom: 12),
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                decoration: BoxDecoration(
                  color: AppColors.error.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: AppColors.error.withValues(alpha: 0.35),
                  ),
                ),
                child: Row(
                  children: [
                    Icon(Icons.error_outline_rounded, color: AppColors.error, size: 18),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        _loadError!,
                        style: TextStyle(fontSize: 12, color: AppColors.error),
                      ),
                    ),
                    TextButton(
                      onPressed: () => _loadProfile(showError: true),
                      child: const Text('Retry'),
                    ),
                  ],
                ),
              ),
            ],

            // Profile Header Card
            GestureDetector(
              onTap: () async {
                await EditProfileScreen.show(context);
                if (mounted) {
                  _loadProfile();
                }
              },
              child: Container(
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  gradient: AppColors.primaryGradient,
                  borderRadius: BorderRadius.circular(24),
                  boxShadow: AppColors.primaryGlow,
                ),
                child: Row(
                  children: [
                    Stack(
                      children: [
                        Container(
                          width: 64,
                          height: 64,
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(20),
                            boxShadow: const [
                              BoxShadow(
                                color: Color(0x1F000000),
                                blurRadius: 12,
                                offset: Offset(0, 4),
                              ),
                            ],
                          ),
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(20),
                            child: (avatarUrl != null && avatarUrl.isNotEmpty)
                                ? Image.network(
                                    avatarUrl,
                                    width: 64,
                                    height: 64,
                                    fit: BoxFit.cover,
                                    errorBuilder: (_, _, _) => Center(
                                      child: Text(
                                        effectiveName.isNotEmpty
                                            ? effectiveName[0].toUpperCase()
                                            : 'V',
                                        style: const TextStyle(
                                          color: AppColors.primary,
                                          fontSize: 26,
                                          fontWeight: FontWeight.w900,
                                        ),
                                      ),
                                    ),
                                  )
                                : Center(
                                    child: Text(
                                      effectiveName.isNotEmpty
                                          ? effectiveName[0].toUpperCase()
                                          : 'V',
                                      style: const TextStyle(
                                        color: AppColors.primary,
                                        fontSize: 26,
                                        fontWeight: FontWeight.w900,
                                      ),
                                    ),
                                  ),
                          ),
                        ),
                        Positioned(
                          bottom: 0,
                          right: 0,
                          child: Container(
                            width: 16,
                            height: 16,
                            decoration: BoxDecoration(
                              color: AppColors.success,
                              shape: BoxShape.circle,
                              border: Border.all(color: Colors.white, width: 2.5),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(width: 16),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Flexible(
                                child: Text(
                                  effectiveName,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 18,
                                    fontWeight: FontWeight.w800,
                                    color: Colors.white,
                                    letterSpacing: -0.3,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                decoration: BoxDecoration(
                                  color: isPro
                                      ? AppColors.goldAccent
                                      : Colors.white.withValues(alpha: 0.25),
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: Text(
                                  isPro ? context.l10n.proBadge : context.l10n.freeBadge,
                                  style: const TextStyle(
                                    fontSize: 10,
                                    fontWeight: FontWeight.w900,
                                    color: Colors.white,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 4),
                          Text(
                            effectiveEmail,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 13,
                              color: Colors.white.withValues(alpha: 0.85),
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: 0.2),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              'Role: $effectiveRole',
                              style: const TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                color: Colors.white,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const Icon(Icons.edit_rounded, color: Colors.white70, size: 20),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 16),

            // Section A: Profile Information
            _buildSectionHeader(context, context.l10n.profileInformation),
            Container(
              key: const Key('profile_info_section'),
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: AppColors.surfaceCardColor(context),
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: AppColors.borderColor(context)),
                boxShadow: AppColors.subtleShadow,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _buildDetailRow(context, 'Full Name', effectiveName),
                  const SizedBox(height: 4),
                  _buildDetailRow(context, 'Email Address', effectiveEmail.isNotEmpty ? effectiveEmail : 'N/A'),
                  const SizedBox(height: 4),
                  _buildDetailRow(context, 'User ID', effectiveUserId),
                  const SizedBox(height: 4),
                  _buildDetailRow(context, 'Account Role', effectiveRole),
                  const SizedBox(height: 4),
                  _buildDetailRow(context, 'Member Since', _formatDate(createdAt)),
                  const SizedBox(height: 12),
                  OutlinedButton.icon(
                    key: const Key('profile_edit_button'),
                    onPressed: () async {
                      await EditProfileScreen.show(context);
                      if (mounted) {
                        _loadProfile();
                      }
                    },
                    icon: const Icon(Icons.edit_rounded, size: 17),
                    label: Text(context.l10n.editProfile),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),

            // Section D (Role-Based): Administrative Access (ONLY for ADMIN & SUPER_ADMIN)
            if (user?.isAdmin == true) ...[
              _buildSectionHeader(context, 'Administrative Access'),
              Container(
                key: const Key('profile_admin_access_section'),
                margin: const EdgeInsets.only(bottom: 16),
                padding: const EdgeInsets.symmetric(vertical: 4),
                decoration: BoxDecoration(
                  color: AppColors.forestGreen.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: AppColors.emeraldGreen, width: 1.5),
                ),
                child: Column(
                  children: [
                    Container(
                      key: const Key('profile_screen_admin_dashboard_item'),
                      child: _buildListOption(
                        context,
                        icon: Icons.admin_panel_settings_rounded,
                        color: AppColors.emeraldGreen,
                        title: 'Admin Dashboard',
                        subtitle: user!.isSuperAdmin
                            ? 'Full access: User & Administrator Management, Analytics & Audit Logs (${user.role})'
                            : 'Open Admin Dashboard for role-permitted operations (${user.role})',
                        onTap: () => Navigator.of(context).pushNamed('/admin'),
                      ),
                    ),
                  ],
                ),
              ),
            ],

          // Upgrade to Pro Promo Card
          if (!isPro)
            Container(
              padding: const EdgeInsets.all(18),
              decoration: BoxDecoration(
                gradient: const LinearGradient(
                  colors: [Color(0xFFFFFBEB), Color(0xFFFEF3C7)],
                ),
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: const Color(0xFFFDE68A)),
                boxShadow: AppColors.subtleShadow,
              ),
              child: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: AppColors.goldAccent,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: const Icon(
                      Icons.workspace_premium_rounded,
                      color: Colors.white,
                      size: 24,
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          context.l10n.vertexDocsProPromo,
                          style: const TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w800,
                            color: Color(0xFF92400E),
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          context.l10n.unlockCloudVaultPromo,
                          style: const TextStyle(fontSize: 12, color: Color(0xFFB45309)),
                        ),
                      ],
                    ),
                  ),
                  ElevatedButton(
                    onPressed: () {
                      Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => const UpgradeToProScreen(),
                        ),
                      );
                    },
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFFD97706),
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                      minimumSize: Size.zero,
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                    child: Text(context.l10n.upgrade, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                  ),
                ],
              ),
            ),
          const SizedBox(height: 16),

          // Section B: Account Settings & Management
          _buildSectionHeader(context, 'Account Management'),
          Container(
            key: const Key('account_settings_section'),
            padding: const EdgeInsets.symmetric(vertical: 8),
            decoration: BoxDecoration(
              color: AppColors.surfaceCardColor(context),
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: AppColors.borderColor(context)),
              boxShadow: AppColors.subtleShadow,
            ),
            child: Column(
              children: [
                _buildListOption(
                  context,
                  icon: Icons.manage_accounts_rounded,
                  color: AppColors.primary,
                  title: context.l10n.accountSettings,
                  subtitle: context.l10n.accountSettingsDesc,
                  onTap: () => AccountSettingsScreen.show(context),
                ),
                Divider(height: 1, indent: 64, color: AppColors.borderColor(context)),
                _buildListOption(
                  context,
                  key: const Key('profile_change_password_item'),
                  icon: Icons.lock_reset_rounded,
                  color: const Color(0xFF7C3AED),
                  title: context.l10n.changePassword,
                  subtitle: context.l10n.changePasswordDesc,
                  onTap: () => AccountSecurityScreen.show(context),
                ),
                Divider(height: 1, indent: 64, color: AppColors.borderColor(context)),
                _buildListOption(
                  context,
                  icon: Icons.devices_rounded,
                  color: const Color(0xFF0284C7),
                  title: context.l10n.activeDevicesAndSessions,
                  subtitle: context.l10n.activeDevicesDesc,
                  onTap: () => ActiveSessionsScreen.show(context),
                ),
                Divider(height: 1, indent: 64, color: AppColors.borderColor(context)),
                _buildListOption(
                  context,
                  icon: Icons.people_alt_rounded,
                  color: const Color(0xFF0284C7),
                  title: context.l10n.teamWorkspace,
                  subtitle: context.l10n.teamWorkspaceDesc,
                  onTap: () => TeamManagementSheet.show(context),
                ),
                Divider(height: 1, indent: 64, color: AppColors.borderColor(context)),
                _buildListOption(
                  context,
                  icon: Icons.draw_rounded,
                  color: AppColors.primary,
                  title: context.l10n.signaturesStamps,
                  subtitle: context.l10n.signaturesStampsDesc,
                  onTap: () => SignaturesManagementSheet.show(context),
                ),
                Divider(height: 1, indent: 64, color: AppColors.borderColor(context)),
                _buildListOption(
                  context,
                  icon: Icons.alt_route_rounded,
                  color: const Color(0xFFD97706),
                  title: context.l10n.automatedWorkflows,
                  subtitle: context.l10n.automatedWorkflowsDesc,
                  onTap: () => WorkflowsManagementSheet.show(context),
                ),
                Divider(height: 1, indent: 64, color: AppColors.borderColor(context)),
                _buildListOption(
                  context,
                  icon: Icons.credit_card_rounded,
                  color: isPro ? AppColors.goldAccent : AppColors.secondary,
                  title: isPro ? context.l10n.manageSubscription : context.l10n.upgradeToPremium,
                  subtitle: isPro
                      ? context.l10n.billingCycleDesc
                      : context.l10n.comparePlansDesc,
                  onTap: () {
                    if (isPro) {
                      Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => const ManageSubscriptionScreen(),
                        ),
                      );
                    } else {
                      Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => const ComparePlansScreen(),
                        ),
                      );
                    }
                  },
                ),
                Divider(height: 1, indent: 64, color: AppColors.borderColor(context)),
                _buildListOption(
                  context,
                  icon: Icons.receipt_long_rounded,
                  color: const Color(0xFF0D9488),
                  title: context.l10n.paymentHistoryReceipts,
                  subtitle: context.l10n.paymentHistoryDesc,
                  onTap: () {
                    Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => const PaymentHistoryScreen(),
                      ),
                    );
                  },
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),

          // Section C: Application Settings & Preferences
          _buildSectionHeader(context, 'Application Settings'),
          Container(
            key: const Key('application_settings_section'),
            margin: const EdgeInsets.only(bottom: 16),
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: AppColors.surfaceCardColor(context),
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: AppColors.borderColor(context)),
              boxShadow: AppColors.subtleShadow,
            ),
            child: Material(
              color: Colors.transparent,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (localeProvider != null) ...[
                    Text(
                      context.l10n.appLanguage,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: AppColors.textColor(context),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        ChoiceChip(
                          label: const Text('English'),
                          selected: localeProvider.languageCode == 'en',
                          onSelected: (_) => localeProvider!.setLanguageCode('en'),
                        ),
                        ChoiceChip(
                          label: const Text('தமிழ்'),
                          selected: localeProvider.languageCode == 'ta',
                          onSelected: (_) => localeProvider!.setLanguageCode('ta'),
                        ),
                        ChoiceChip(
                          label: const Text('हिन्दी'),
                          selected: localeProvider.languageCode == 'hi',
                          onSelected: (_) => localeProvider!.setLanguageCode('hi'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                  ],
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(
                      'Push Notifications',
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: AppColors.textColor(context),
                      ),
                    ),
                    subtitle: Text(
                      'Document & account security alerts',
                      style: TextStyle(
                        fontSize: 12,
                        color: AppColors.textSecondaryColor(context),
                      ),
                    ),
                    value: _pushNotifications,
                    onChanged: _isSavingPrefs
                        ? null
                        : (val) => _updateNotificationPreference(push: val),
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(
                      'Email Notifications',
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: AppColors.textColor(context),
                      ),
                    ),
                    subtitle: Text(
                      'Account notices & activity summaries',
                      style: TextStyle(
                        fontSize: 12,
                        color: AppColors.textSecondaryColor(context),
                      ),
                    ),
                    value: _emailNotifications,
                    onChanged: _isSavingPrefs
                        ? null
                        : (val) => _updateNotificationPreference(email: val),
                  ),
                ],
                ),
              ),
            ),

          // System Diagnostics & Vault Status
          Container(
            padding: const EdgeInsets.symmetric(vertical: 8),
            decoration: BoxDecoration(
              color: AppColors.surfaceCardColor(context),
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: AppColors.borderColor(context)),
              boxShadow: AppColors.subtleShadow,
            ),
            child: Column(
              children: [
                _buildListOption(
                  context,
                  icon: Icons.inventory_2_rounded,
                  color: const Color(0xFF059669),
                  title: context.l10n.localVaultStorageAllocation,
                  subtitle: context.l10n.usedOfDeviceQuota(FileUtils.formatBytes(docProvider.actualVaultUsageBytes)),
                  onTap: () => _showStorageAllocationDetails(context, docProvider),
                ),
                Divider(height: 1, indent: 64, color: AppColors.borderColor(context)),
                _buildListOption(
                  context,
                  icon: Icons.security_rounded,
                  color: AppColors.primaryColor(context),
                  title: context.l10n.cryptographicSecurityPosture,
                  subtitle: context.l10n.securityPostureDesc,
                  onTap: () => _showSecurityStatusDetails(context),
                ),
                Divider(height: 1, indent: 64, color: AppColors.borderColor(context)),
                _buildListOption(
                  context,
                  icon: Icons.dns_rounded,
                  color: const Color(0xFF475569),
                  title: context.l10n.backendApiConnection,
                  subtitle: context.l10n.backendApiDesc,
                  onTap: () => ServerConfigDialog.show(context),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),

          // Logout Action (STEP 5: Logout)
          Container(
            decoration: BoxDecoration(
              color: AppColors.surfaceCardColor(context),
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: AppColors.error.withValues(alpha: 0.2)),
            ),
            child: _buildListOption(
              context,
              icon: Icons.logout_rounded,
              color: AppColors.error,
              title: context.l10n.signOut,
              subtitle: context.l10n.signOutDesc,
              isDestructive: true,
              onTap: () => _confirmLogout(context),
            ),
          ),
          const SizedBox(height: 28),
        ],
      ),
      ),
    );
  }

  Widget _buildSectionHeader(BuildContext context, String title) {
    return Padding(
      padding: const EdgeInsets.only(left: 4, bottom: 8),
      child: Text(
        title,
        style: TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w800,
          letterSpacing: 0.3,
          color: AppColors.textSecondaryColor(context),
        ),
      ),
    );
  }

  Widget _buildListOption(
    BuildContext context, {
    Key? key,
    required IconData icon,
    required Color color,
    required String title,
    required String subtitle,
    required VoidCallback onTap,
    bool isDestructive = false,
  }) {
    return InkWell(
      key: key,
      onTap: onTap,
      borderRadius: BorderRadius.circular(16),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: color.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(icon, color: color, size: 22),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      color: isDestructive ? AppColors.error : AppColors.textColor(context),
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    style: TextStyle(
                      fontSize: 12,
                      color: isDestructive
                          ? AppColors.error.withValues(alpha: 0.7)
                          : AppColors.textSecondaryColor(context),
                    ),
                  ),
                ],
              ),
            ),
            Icon(
              Icons.arrow_forward_ios_rounded,
              color: isDestructive ? AppColors.error : AppColors.textSecondaryColor(context),
              size: 16,
            ),
          ],
        ),
      ),
    );
  }
}
