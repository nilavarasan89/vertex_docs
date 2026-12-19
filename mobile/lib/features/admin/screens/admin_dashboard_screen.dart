import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../core/constants/app_colors.dart';
import '../../auth/models/user_model.dart';
import '../../auth/providers/auth_provider.dart';
import '../services/admin_api_service.dart';
import '../widgets/admin_dashboard_cards.dart';
import '../widgets/tool_usage_analytics_view.dart';

class _AdminModule {
  final String id;
  final String title;
  final IconData icon;
  final String permission;
  const _AdminModule(this.id, this.title, this.icon, this.permission);
}

const List<_AdminModule> _allAdminModules = [
  _AdminModule(
    'overview',
    'Overview',
    Icons.dashboard_rounded,
    'DASHBOARD_VIEW',
  ),
  _AdminModule('users', 'User Management', Icons.people_rounded, 'USERS_VIEW'),
  _AdminModule(
    'subscriptions',
    'Subscriptions',
    Icons.repeat_rounded,
    'SUBSCRIPTIONS_VIEW',
  ),
  _AdminModule('payments', 'Payments', Icons.payments_rounded, 'PAYMENTS_VIEW'),
  _AdminModule('ai', 'AI Usage', Icons.smart_toy_rounded, 'AI_VIEW'),
  _AdminModule(
    'documents',
    'Document Analytics',
    Icons.analytics_rounded,
    'DOCUMENTS_VIEW',
  ),
  _AdminModule(
    'tool_analytics',
    'Tool Usage & Time Tracking',
    Icons.query_stats_rounded,
    'DOCUMENTS_VIEW',
  ),
  _AdminModule('storage', 'Storage', Icons.cloud_done_rounded, 'STORAGE_VIEW'),
  _AdminModule(
    'notifications',
    'Notifications',
    Icons.campaign_rounded,
    'NOTIFICATIONS_VIEW',
  ),
  _AdminModule(
    'support',
    'Support Tickets',
    Icons.support_agent_rounded,
    'SUPPORT_VIEW',
  ),
  _AdminModule(
    'health',
    'System Health',
    Icons.monitor_heart_rounded,
    'SYSTEM_HEALTH_VIEW',
  ),
  _AdminModule(
    'roles',
    'Roles & Permissions',
    Icons.admin_panel_settings_rounded,
    'ROLES_VIEW',
  ),
  _AdminModule('audit', 'Audit Logs', Icons.policy_rounded, 'AUDIT_LOGS_VIEW'),
  _AdminModule(
    'login_history',
    'Login History',
    Icons.history_rounded,
    'AUDIT_LOGS_VIEW',
  ),
  _AdminModule(
    'settings',
    'Admin Settings',
    Icons.settings_rounded,
    'SETTINGS_SELF_MANAGE',
  ),
];

class AdminDashboardScreen extends StatefulWidget {
  final bool enableAutoRefresh;
  final AdminDashboardStats? initialOverview;
  final AdminApiService? apiService;

  const AdminDashboardScreen({
    super.key,
    this.enableAutoRefresh = true,
    this.initialOverview,
    this.apiService,
  });

  static Future<void> show(BuildContext context) {
    return Navigator.of(context)
        .push(MaterialPageRoute(builder: (_) => const AdminDashboardScreen()));
  }

  @override
  State<AdminDashboardScreen> createState() => _AdminDashboardScreenState();
}

class _AdminDashboardScreenState extends State<AdminDashboardScreen> {
  late final AdminApiService _service = widget.apiService ?? AdminApiService();
  String _activeModule = 'overview';
  Timer? _refreshTimer;

  bool _loading = false;
  String? _error;

  AdminDashboardStats? _overview;
  Map<String, dynamic>? _presence;
  List<AdminUserItem> _users = [];
  Map<String, dynamic>? _subscriptions;
  Map<String, dynamic>? _payments;
  Map<String, dynamic>? _aiData;
  Map<String, dynamic>? _docAnalytics;
  Map<String, dynamic>? _storageData;
  List<Map<String, dynamic>> _notifications = [];
  List<Map<String, dynamic>> _tickets = [];
  Map<String, dynamic>? _healthData;
  Map<String, dynamic>? _rolesData;
  List<AdminUserItem> _adminUsers = [];
  List<AdminAuditLogItem> _auditLogs = [];
  List<AdminLoginHistoryItem> _loginHistory = [];

  final TextEditingController _userSearchController = TextEditingController();
  final TextEditingController _settingsEmailCtrl = TextEditingController();
  final TextEditingController _settingsEmailPassCtrl = TextEditingController();
  final TextEditingController _settingsCurPassCtrl = TextEditingController();
  final TextEditingController _settingsNewPassCtrl = TextEditingController();
  final TextEditingController _maintenanceMsgCtrl = TextEditingController();

  int _usersPage = 1;
  String _usersRoleFilter = 'ALL';
  String _usersStatusFilter = 'ALL';
  String _paymentsStatusFilter = 'ALL';
  String _supportStatusFilter = 'ALL';
  bool _maintenanceEnabled = false;

  String _analyticsSubTab = 'documents';
  bool _loginHistoryOnly = false;
  bool _isFetching = false;

  @override
  void initState() {
    super.initState();
    _overview = widget.initialOverview;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final user = context.read<AuthProvider>().currentUser;
      if (user != null && user.isAdmin && widget.initialOverview == null) {
        _loadActiveModule();
        if (widget.enableAutoRefresh) {
          _refreshTimer = Timer.periodic(const Duration(seconds: 30), (_) {
            if (mounted &&
                (_activeModule == 'overview' || _activeModule == 'health')) {
              _loadActiveModule(silent: true);
            }
          });
        }
      }
    });
  }

  @override
  void dispose() {
    _refreshTimer?.cancel();
    _userSearchController.dispose();
    _settingsEmailCtrl.dispose();
    _settingsEmailPassCtrl.dispose();
    _settingsCurPassCtrl.dispose();
    _settingsNewPassCtrl.dispose();
    _maintenanceMsgCtrl.dispose();
    super.dispose();
  }

  void _showSnack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  void _selectModule(String moduleId, {String? analyticsTab}) {
    if (!mounted) return;
    setState(() {
      _activeModule = moduleId;
      if (moduleId == 'login_history') {
        _loginHistoryOnly = true;
      } else if (moduleId == 'audit') {
        _loginHistoryOnly = false;
      }
      if (analyticsTab != null) {
        _analyticsSubTab = analyticsTab;
      }
    });
    _loadActiveModule();
  }

  String _resolveEffectiveModule(UserModel? user) {
    if (_activeModule == 'analytics') {
      if (user == null) return _analyticsSubTab;
      final allowedTabs = <String>[
        if (user.hasAdminPermission('DOCUMENTS_VIEW')) 'tool_analytics',
        if (user.hasAdminPermission('DOCUMENTS_VIEW')) 'documents',
        if (user.hasAdminPermission('AI_VIEW')) 'ai',
        if (user.hasAdminPermission('STORAGE_VIEW')) 'storage',
        if (user.hasAdminPermission('SYSTEM_HEALTH_VIEW')) 'health',
      ];
      if (allowedTabs.isNotEmpty && !allowedTabs.contains(_analyticsSubTab)) {
        _analyticsSubTab = allowedTabs.first;
      }
      return _analyticsSubTab;
    }
    return _activeModule;
  }

  Future<void> _loadActiveModule({bool silent = false}) async {
    if (silent && _isFetching) return;
    _isFetching = true;
    final user = mounted ? context.read<AuthProvider>().currentUser : null;
    final targetModule = _resolveEffectiveModule(user);

    if (!silent && mounted) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      switch (targetModule) {
        case 'overview':
          _overview = await _service.getDashboardStats();
          if (user != null && user.hasAdminPermission('USERS_VIEW')) {
            try {
              _presence = await _service.getPresence();
            } catch (_) {}
          }
          break;
        case 'users':
          _users = await _service.listUsers(
            page: _usersPage,
            search: _userSearchController.text,
            role: _usersRoleFilter,
            status: _usersStatusFilter,
          );
          try {
            _presence = await _service.getPresence();
          } catch (_) {}
          break;
        case 'subscriptions':
          _subscriptions = await _service.getSubscriptions();
          break;
        case 'payments':
          _payments = await _service.getPayments(status: _paymentsStatusFilter);
          break;
        case 'ai':
          _aiData = await _service.getAiManagement();
          break;
        case 'documents':
          _docAnalytics = await _service.getDocumentAnalytics();
          break;
        case 'tool_analytics':
          // Managed directly by ToolUsageAnalyticsView
          break;
        case 'storage':
          _storageData = await _service.getStorageOverview();
          break;
        case 'notifications':
          _notifications = await _service.getNotifications();
          break;
        case 'support':
          _tickets = await _service.getSupportTickets(
            status: _supportStatusFilter,
          );
          break;
        case 'health':
          _healthData = await _service.getSystemHealth();
          break;
        case 'roles':
          final rolesRes = await _service.getRolesMatrix();
          _rolesData = rolesRes;
          List<AdminUserItem>? loadedAdmins;
          try {
            final directAdmins = (await _service.listAdmins())
                .where((u) => u.role.toUpperCase() != 'USER')
                .toList();
            if (directAdmins.isNotEmpty) {
              loadedAdmins = directAdmins;
            }
          } catch (_) {
            // Fall back to /admin/users for compatibility with legacy mocks
          }
          if (loadedAdmins == null) {
            final usersRes = await _service.listUsers(limit: 50);
            loadedAdmins = usersRes
                .where((u) => u.role.toUpperCase() != 'USER')
                .toList();
          }
          _adminUsers = loadedAdmins;
          break;
        case 'audit':
        case 'login_history':
          if (targetModule == 'login_history' || _loginHistoryOnly) {
            _loginHistory = await _service.getLoginHistory();
          } else {
            _auditLogs = await _service.getAuditLogs();
          }
          break;
        case 'settings':
          if (user != null &&
              user.hasAdminPermission('SETTINGS_SYSTEM_MANAGE')) {
            try {
              final sys = await _service.getSystemSettings();
              _maintenanceEnabled = sys['maintenanceBannerEnabled'] == true;
              _maintenanceMsgCtrl.text =
                  sys['maintenanceMessage']?.toString() ?? '';
            } catch (_) {}
          }
          break;
      }
      if (mounted) {
        setState(() => _loading = false);
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = e.toString();
          _loading = false;
        });
      }
    } finally {
      _isFetching = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthProvider>();
    final user = auth.currentUser;

    // Hard UI guard: never expose Admin Control Center to non-admin users
    if (user == null || !user.isAdmin) {
      return Scaffold(
        backgroundColor: AppColors.backgroundColor(context),
        appBar: AppBar(title: const Text('Access Restricted')),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.lock_outline_rounded,
                  size: 56,
                  color: AppColors.error,
                ),
                const SizedBox(height: 16),
                Text(
                  'Administrator privileges required',
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                    color: AppColors.textColor(context),
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  'Your account does not have permission to access the Admin Control Center.',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: AppColors.textSecondaryColor(context),
                  ),
                ),
                const SizedBox(height: 20),
                ElevatedButton(
                  onPressed: () =>
                      Navigator.of(context).pushReplacementNamed('/dashboard'),
                  child: const Text('Return to Dashboard'),
                ),
              ],
            ),
          ),
        ),
      );
    }

    final permittedModules = _allAdminModules
        .where((m) => user.hasAdminPermission(m.permission))
        .toList();
    final hasAnalyticsAccess =
        user.hasAdminPermission('DOCUMENTS_VIEW') ||
        user.hasAdminPermission('AI_VIEW') ||
        user.hasAdminPermission('STORAGE_VIEW') ||
        user.hasAdminPermission('SYSTEM_HEALTH_VIEW');

    final isAnalyticsActive = _activeModule == 'analytics';
    final currentModule = permittedModules.any((m) => m.id == _activeModule)
        ? permittedModules.firstWhere((m) => m.id == _activeModule)
        : (permittedModules.isNotEmpty
              ? permittedModules.first
              : _allAdminModules.first);
    final effectiveModuleId = (isAnalyticsActive && hasAnalyticsAccess)
        ? 'analytics'
        : currentModule.id;
    final currentTitle = effectiveModuleId == 'analytics'
        ? 'Analytics'
        : currentModule.title;

    final bottomNavItems = <_AdminModule>[
      if (user.hasAdminPermission('DASHBOARD_VIEW'))
        const _AdminModule(
          'overview',
          'Overview',
          Icons.dashboard_rounded,
          'DASHBOARD_VIEW',
        ),
      if (user.hasAdminPermission('USERS_VIEW'))
        const _AdminModule(
          'users',
          'Users',
          Icons.people_rounded,
          'USERS_VIEW',
        ),
      if (hasAnalyticsAccess)
        const _AdminModule(
          'analytics',
          'Analytics',
          Icons.analytics_rounded,
          'DOCUMENTS_VIEW',
        ),
      if (user.hasAdminPermission('AUDIT_LOGS_VIEW'))
        const _AdminModule(
          'audit',
          'Logs',
          Icons.policy_rounded,
          'AUDIT_LOGS_VIEW',
        ),
      if (user.hasAdminPermission('SETTINGS_SELF_MANAGE'))
        const _AdminModule(
          'settings',
          'Settings',
          Icons.settings_rounded,
          'SETTINGS_SELF_MANAGE',
        ),
    ];

    String navTargetId = effectiveModuleId;
    if (navTargetId == 'documents' ||
        navTargetId == 'tool_analytics' ||
        navTargetId == 'ai' ||
        navTargetId == 'storage' ||
        navTargetId == 'health') {
      navTargetId = 'analytics';
    } else if (navTargetId == 'login_history') {
      navTargetId = 'audit';
    }
    final navIdx = bottomNavItems.indexWhere((m) => m.id == navTargetId);
    final selectedNavIndex = navIdx >= 0 ? navIdx : 0;

    return Scaffold(
      backgroundColor: AppColors.backgroundColor(context),
      drawer: Drawer(
        backgroundColor: AppColors.surfaceColor(context),
        child: SafeArea(
          child: Column(
            children: [
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(16),
                decoration: const BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [AppColors.forestGreen, Color(0xFF004D2A)],
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'JM Vertex Docs',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                        color: Colors.white,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      user.email,
                      style: TextStyle(
                        fontSize: 12,
                        color: Colors.white.withValues(alpha: 0.9),
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      user.role,
                      style: const TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFFB9F6CA),
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: ListView.builder(
                  itemCount: permittedModules.length,
                  itemBuilder: (ctx, i) {
                    final mod = permittedModules[i];
                    final selected = mod.id == effectiveModuleId;
                    return ListTile(
                      leading: Icon(
                        mod.icon,
                        color: selected
                            ? AppColors.primaryColor(context)
                            : AppColors.textSecondaryColor(context),
                      ),
                      title: Text(
                        mod.title,
                        style: TextStyle(
                          fontWeight: selected
                              ? FontWeight.bold
                              : FontWeight.normal,
                          color: selected
                              ? AppColors.primaryColor(context)
                              : AppColors.textColor(context),
                        ),
                      ),
                      selected: selected,
                      onTap: () {
                        Navigator.of(context).pop();
                        _selectModule(mod.id);
                      },
                    );
                  },
                ),
              ),
              const Divider(height: 1),
              ListTile(
                key: const Key('admin_drawer_user_dashboard_item'),
                leading: Icon(
                  Icons.home_rounded,
                  color: AppColors.primaryColor(context),
                ),
                title: Text(
                  'User Dashboard',
                  style: TextStyle(color: AppColors.textColor(context)),
                ),
                subtitle: Text(
                  'Return to normal workspace',
                  style: TextStyle(
                    fontSize: 12,
                    color: AppColors.textSecondaryColor(context),
                  ),
                ),
                onTap: () {
                  Navigator.of(context).pop();
                  _switchToUserDashboard();
                },
              ),
              ListTile(
                leading: Icon(Icons.logout_rounded, color: AppColors.error),
                title: Text('Logout', style: TextStyle(color: AppColors.error)),
                onTap: () => _handleLogout(auth),
              ),
            ],
          ),
        ),
      ),
      body: Builder(
        builder: (scaffoldCtx) => Column(
          children: [
            AdminDashboardHeader(
              user: user,
              moduleTitle: currentTitle,
              onMenuTap: () => Scaffold.of(scaffoldCtx).openDrawer(),
              onSwitchToUserDashboard: _switchToUserDashboard,
              onNotificationsTap: user.hasAdminPermission('NOTIFICATIONS_VIEW')
                  ? () => _selectModule('notifications')
                  : null,
              onRefresh: () => _loadActiveModule(),
              onLogout: () => _handleLogout(auth),
            ),
            Expanded(
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : _error != null
                  ? _buildErrorView(context)
                  : RefreshIndicator(
                      onRefresh: () => _loadActiveModule(),
                      child: _buildModuleBody(context, effectiveModuleId, user),
                    ),
            ),
          ],
        ),
      ),
      bottomNavigationBar: bottomNavItems.length >= 2
          ? NavigationBar(
              backgroundColor: AppColors.surfaceColor(context),
              indicatorColor: AppColors.emeraldGreen.withValues(alpha: 0.16),
              selectedIndex: selectedNavIndex,
              onDestinationSelected: (idx) {
                if (idx >= 0 && idx < bottomNavItems.length) {
                  _selectModule(bottomNavItems[idx].id);
                }
              },
              destinations: bottomNavItems
                  .map(
                    (m) => NavigationDestination(
                      icon: Icon(
                        m.icon,
                        color: AppColors.textSecondaryColor(context),
                      ),
                      selectedIcon: Icon(
                        m.icon,
                        color: AppColors.primaryColor(context),
                      ),
                      label: m.title,
                    ),
                  )
                  .toList(),
            )
          : null,
    );
  }

  void _switchToUserDashboard() {
    if (!mounted) return;
    if (Navigator.of(context).canPop()) {
      Navigator.of(context).pop();
    } else {
      Navigator.of(context).pushReplacementNamed('/dashboard');
    }
  }

  Future<void> _handleLogout(AuthProvider auth) async {
    final nav = Navigator.of(context);
    await auth.logout();
    if (mounted) {
      nav.pushNamedAndRemoveUntil('/login', (_) => false);
    }
  }

  Widget _buildErrorView(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.error_outline_rounded, size: 48, color: AppColors.error),
            const SizedBox(height: 12),
            Text(
              _error ?? 'Request failed',
              textAlign: TextAlign.center,
              style: TextStyle(color: AppColors.textColor(context)),
            ),
            const SizedBox(height: 12),
            ElevatedButton(
              onPressed: () => _loadActiveModule(),
              child: const Text('Retry'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildModuleBody(BuildContext context, String id, UserModel user) {
    switch (id) {
      case 'overview':
        return _buildOverview(context, user);
      case 'users':
        return _buildUsers(context, user);
      case 'analytics':
        return _buildAnalyticsHub(context, user);
      case 'subscriptions':
        return _buildSubscriptions(context, user);
      case 'payments':
        return _buildPayments(context, user);
      case 'ai':
        return _buildAiUsage(context);
      case 'documents':
        return _buildDocuments(context);
      case 'tool_analytics':
        return ToolUsageAnalyticsView(api: _service);
      case 'storage':
        return _buildStorage(context);
      case 'notifications':
        return _buildNotifications(context, user);
      case 'support':
        return _buildSupport(context, user);
      case 'health':
        return _buildSystemHealth(context);
      case 'roles':
        return _buildRoles(context, user);
      case 'audit':
      case 'login_history':
        return _buildAuditLogs(context);
      case 'settings':
        return _buildSettings(context, user);
      default:
        return _buildOverview(context, user);
    }
  }

  Widget _buildAnalyticsHub(BuildContext context, UserModel user) {
    final tabs = <_AdminModule>[
      if (user.hasAdminPermission('DOCUMENTS_VIEW'))
        const _AdminModule(
          'tool_analytics',
          'Tool Usage & Time Tracking',
          Icons.query_stats_rounded,
          'DOCUMENTS_VIEW',
        ),
      if (user.hasAdminPermission('DOCUMENTS_VIEW'))
        const _AdminModule(
          'documents',
          'Documents',
          Icons.description_rounded,
          'DOCUMENTS_VIEW',
        ),
      if (user.hasAdminPermission('AI_VIEW'))
        const _AdminModule(
          'ai',
          'AI Monitoring',
          Icons.smart_toy_rounded,
          'AI_VIEW',
        ),
      if (user.hasAdminPermission('STORAGE_VIEW'))
        const _AdminModule(
          'storage',
          'Storage',
          Icons.cloud_done_rounded,
          'STORAGE_VIEW',
        ),
      if (user.hasAdminPermission('SYSTEM_HEALTH_VIEW'))
        const _AdminModule(
          'health',
          'System Health',
          Icons.monitor_heart_rounded,
          'SYSTEM_HEALTH_VIEW',
        ),
    ];
    if (tabs.isEmpty) {
      return const Center(child: Text('No analytics modules available'));
    }
    final activeTab = tabs.any((t) => t.id == _analyticsSubTab)
        ? _analyticsSubTab
        : tabs.first.id;

    Widget content;
    switch (activeTab) {
      case 'ai':
        content = _buildAiUsage(context);
        break;
      case 'storage':
        content = _buildStorage(context);
        break;
      case 'health':
        content = _buildSystemHealth(context);
        break;
      case 'tool_analytics':
        content = ToolUsageAnalyticsView(api: _service);
        break;
      case 'documents':
      default:
        content = _buildDocuments(context);
        break;
    }

    return Column(
      children: [
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
          child: Row(
            children: tabs.map((t) {
              final selected = t.id == activeTab;
              return Padding(
                padding: const EdgeInsets.only(right: 8),
                child: ChoiceChip(
                  label: Text(t.title),
                  selected: selected,
                  selectedColor: AppColors.emeraldGreen.withValues(alpha: 0.18),
                  onSelected: (_) {
                    if (!selected) {
                      _selectModule('analytics', analyticsTab: t.id);
                    }
                  },
                ),
              );
            }).toList(),
          ),
        ),
        Expanded(child: content),
      ],
    );
  }

  Widget _kpiCard(
    BuildContext context,
    String label,
    String value,
    String sub,
  ) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.surfaceCardColor(context),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.borderColor(context)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: TextStyle(
              fontSize: 12,
              color: AppColors.textSecondaryColor(context),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            value,
            style: TextStyle(
              fontSize: 20,
              fontWeight: FontWeight.bold,
              color: AppColors.textColor(context),
            ),
          ),
          const SizedBox(height: 4),
          Text(
            sub,
            style: TextStyle(
              fontSize: 11,
              color: AppColors.textSecondaryColor(context),
            ),
          ),
        ],
      ),
    );
  }

  String _formatBytes(int bytes) {
    if (bytes <= 0) return '0 B';
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  Widget _buildOverview(BuildContext context, UserModel user) {
    final s = _overview;
    if (s == null) return const Center(child: Text('Data unavailable'));
    final inr = (s.verifiedRevenuePaise / 100).toStringAsFixed(2);
    final canUsers = user.hasAdminPermission('USERS_VIEW');
    final canDocs = user.hasAdminPermission('DOCUMENTS_VIEW');
    final canAnalytics =
        canDocs ||
        user.hasAdminPermission('AI_VIEW') ||
        user.hasAdminPermission('STORAGE_VIEW') ||
        user.hasAdminPermission('SYSTEM_HEALTH_VIEW');
    final canSettings = user.hasAdminPermission('SETTINGS_SELF_MANAGE');
    final canAudit = user.hasAdminPermission('AUDIT_LOGS_VIEW');

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        AdminWelcomeCard(user: user),
        const SizedBox(height: 16),
        GridView.count(
          crossAxisCount: 2,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          crossAxisSpacing: 12,
          mainAxisSpacing: 12,
          childAspectRatio: 1.42,
          children: [
            AdminStatCard(
              label: 'Total Users',
              value: '${s.totalUsers}',
              subtitle:
                  '${s.activeUsers} active • ${s.suspendedUsers} inactive',
              icon: Icons.people_rounded,
              accentColor: AppColors.emeraldGreen,
              onTap: canUsers ? () => _selectModule('users') : null,
            ),
            AdminStatCard(
              label: 'Total Admins',
              value: '${s.totalAdmins}',
              subtitle: 'Admin & Super Admin accounts',
              icon: Icons.admin_panel_settings_rounded,
              accentColor: AppColors.forestGreen,
              onTap: user.hasAdminPermission('ROLES_VIEW')
                  ? () => _selectModule('roles')
                  : null,
            ),
            AdminStatCard(
              label: 'PDF Tools & AI',
              value: '${s.completedDocumentOps}',
              subtitle:
                  'Conv: ${s.pdfConversions} • Comp: ${s.pdfCompressions} • Merge: ${s.pdfMerges} • AI: ${s.aiRequests}',
              icon: Icons.picture_as_pdf_rounded,
              accentColor: const Color(0xFF0284C7),
              onTap: canDocs ? () => _selectModule('documents') : null,
            ),
            AdminStatCard(
              label: 'Verified Revenue',
              value: '₹$inr',
              subtitle:
                  '${s.successfulPayments} captured • ${s.failedPayments} failed',
              icon: Icons.currency_rupee_rounded,
              accentColor: AppColors.forestGreen,
              onTap: user.hasAdminPermission('PAYMENTS_VIEW')
                  ? () => _selectModule('payments')
                  : null,
            ),
            AdminStatCard(
              label: 'Subscriptions',
              value: '${s.premiumUsers} Pro',
              subtitle: '${s.freeUsers} Free • ${s.newRegistrations} new',
              icon: Icons.workspace_premium_rounded,
              accentColor: AppColors.emeraldGreen,
              onTap: user.hasAdminPermission('SUBSCRIPTIONS_VIEW')
                  ? () => _selectModule('subscriptions')
                  : null,
            ),
            AdminStatCard(
              label: 'Storage Used',
              value: _formatBytes(s.totalStorageBytes),
              subtitle:
                  '${s.totalDocuments} docs • ${s.completedDocumentOps} ops',
              icon: Icons.cloud_done_rounded,
              accentColor: const Color(0xFF0284C7),
              onTap: user.hasAdminPermission('STORAGE_VIEW')
                  ? () => _selectModule('storage')
                  : null,
            ),
          ],
        ),
        if (_presence != null && canUsers) ...[
          const SizedBox(height: 16),
          _buildPresenceSummaryCard(context, _presence!),
        ],
        const SizedBox(height: 18),
        Text(
          'Quick Actions',
          style: TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w800,
            color: AppColors.textColor(context),
          ),
        ),
        const SizedBox(height: 10),
        GridView.count(
          crossAxisCount: 2,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          crossAxisSpacing: 10,
          mainAxisSpacing: 10,
          childAspectRatio: 2.35,
          children: [
            AdminQuickActionCard(
              title: 'Manage Users',
              subtitle: 'Accounts & roles',
              icon: Icons.manage_accounts_rounded,
              onTap: canUsers ? () => _selectModule('users') : null,
            ),
            AdminQuickActionCard(
              title: 'View Documents',
              subtitle: 'Document activity',
              icon: Icons.description_rounded,
              onTap: canDocs ? () => _selectModule('documents') : null,
            ),
            AdminQuickActionCard(
              title: 'View Analytics',
              subtitle: 'AI, storage & health',
              icon: Icons.analytics_rounded,
              onTap: canAnalytics ? () => _selectModule('analytics') : null,
            ),
            AdminQuickActionCard(
              title: 'Settings',
              subtitle: 'Email & security',
              icon: Icons.settings_rounded,
              onTap: canSettings ? () => _selectModule('settings') : null,
            ),
          ],
        ),
        const SizedBox(height: 18),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              'Recent Admin Activity',
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w800,
                color: AppColors.textColor(context),
              ),
            ),
            if (canAudit)
              TextButton(
                onPressed: () => _selectModule('audit'),
                child: Text(
                  'View All',
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    color: AppColors.primaryColor(context),
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 8),
        if (s.recentActivity.isEmpty)
          Card(
            elevation: 0,
            color: AppColors.surfaceCardColor(context),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
              side: BorderSide(color: AppColors.borderColor(context)),
            ),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Text(
                'No recent activity recorded.',
                style: TextStyle(color: AppColors.textSecondaryColor(context)),
              ),
            ),
          )
        else
          ...s.recentActivity.map((a) {
            final ts = DateTime.tryParse(a['createdAt']?.toString() ?? '');
            return AdminActivityTile(
              action: a['action']?.toString() ?? '',
              actorEmail: a['actorEmail']?.toString() ?? '',
              actorRole: a['actorRole']?.toString(),
              result: a['result']?.toString() ?? 'SUCCESS',
              timestamp: ts,
            );
          }),
        if (_presence != null && canUsers) ...[
          const SizedBox(height: 18),
          _buildRecentAuthEventsSection(context, _presence!),
        ],
      ],
    );
  }

  Widget _buildPresenceSummaryCard(
    BuildContext context,
    Map<String, dynamic> presence,
  ) {
    final onlineCount = presence['onlineCount'] ?? 0;
    final offlineCount = presence['offlineCount'] ?? 0;
    final activeSessions = presence['activeSessionsCount'] ?? 0;
    final onlineUsers =
        (presence['onlineUsers'] as List<dynamic>? ?? [])
            .map((e) => Map<String, dynamic>.from(e as Map))
            .toList();

    return Card(
      elevation: 0,
      color: AppColors.surfaceCardColor(context),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: AppColors.borderColor(context)),
      ),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  Icons.sensors_rounded,
                  size: 18,
                  color: AppColors.emeraldGreen,
                ),
                const SizedBox(width: 8),
                Text(
                  'Live Presence & Sessions',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w800,
                    color: AppColors.textColor(context),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                _presencePill(
                  context,
                  'Online: $onlineCount',
                  AppColors.emeraldGreen,
                ),
                _presencePill(
                  context,
                  'Offline: $offlineCount',
                  AppColors.textSecondaryColor(context),
                ),
                _presencePill(
                  context,
                  'Active Sessions: $activeSessions',
                  const Color(0xFF0284C7),
                ),
              ],
            ),
            if (onlineUsers.isNotEmpty) ...[
              const SizedBox(height: 10),
              ...onlineUsers.take(5).map((u) {
                final name = (u['fullName'] ?? u['email'] ?? '').toString();
                final email = (u['email'] ?? '').toString();
                final sessions = u['activeSessionCount'] ?? 0;
                return Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Row(
                    children: [
                      Container(
                        width: 8,
                        height: 8,
                        decoration: const BoxDecoration(
                          color: AppColors.emeraldGreen,
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          '$name ($email)',
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12,
                            color: AppColors.textColor(context),
                          ),
                        ),
                      ),
                      Text(
                        '${u['role'] ?? 'USER'} • $sessions sess',
                        style: TextStyle(
                          fontSize: 11,
                          color: AppColors.textSecondaryColor(context),
                        ),
                      ),
                    ],
                  ),
                );
              }),
            ],
          ],
        ),
      ),
    );
  }

  Widget _presencePill(BuildContext context, String label, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w700,
          color: color,
        ),
      ),
    );
  }

  Widget _buildRecentAuthEventsSection(
    BuildContext context,
    Map<String, dynamic> presence,
  ) {
    final events =
        (presence['recentAuthEvents'] as List<dynamic>? ?? [])
            .map((e) => Map<String, dynamic>.from(e as Map))
            .toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Recent Login / Logout Events',
          style: TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w800,
            color: AppColors.textColor(context),
          ),
        ),
        const SizedBox(height: 8),
        if (events.isEmpty)
          Card(
            elevation: 0,
            color: AppColors.surfaceCardColor(context),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
              side: BorderSide(color: AppColors.borderColor(context)),
            ),
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Text(
                'No recent login or logout events.',
                style: TextStyle(color: AppColors.textSecondaryColor(context)),
              ),
            ),
          )
        else
          ...events.take(8).map((ev) {
            final eventType = (ev['eventType'] ?? 'LOGIN').toString();
            final email = (ev['email'] ?? '').toString();
            final role = (ev['role'] ?? '').toString();
            final createdAt = (ev['createdAt'] ?? '').toString();
            final color = eventType == 'LOGOUT'
                ? const Color(0xFF0284C7)
                : eventType == 'LOGIN_FAILED'
                    ? AppColors.error
                    : AppColors.emeraldGreen;
            return Card(
              elevation: 0,
              color: AppColors.surfaceCardColor(context),
              margin: const EdgeInsets.only(bottom: 6),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
                side: BorderSide(color: AppColors.borderColor(context)),
              ),
              child: ListTile(
                dense: true,
                leading: _presencePill(context, eventType, color),
                title: Text(
                  email,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: AppColors.textColor(context),
                  ),
                ),
                subtitle: Text(
                  '$role • $createdAt',
                  style: TextStyle(
                    fontSize: 11,
                    color: AppColors.textSecondaryColor(context),
                  ),
                ),
              ),
            );
          }),
      ],
    );
  }

  Widget _buildUsers(BuildContext context, UserModel currentUser) {
    final canManage = currentUser.hasAdminPermission('USERS_MANAGE');
    final canRole = currentUser.hasAdminPermission('ROLES_MANAGE');
    final onlineIds = <String>{
      for (final item in (_presence?['onlineUsers'] as List<dynamic>? ?? []))
        if (item is Map && item['id'] != null) item['id'].toString(),
    };
    return Column(
      children: [
        if (_presence != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                _presencePill(
                  context,
                  'Online: ${_presence!['onlineCount'] ?? 0}',
                  AppColors.emeraldGreen,
                ),
                _presencePill(
                  context,
                  'Offline: ${_presence!['offlineCount'] ?? 0}',
                  AppColors.textSecondaryColor(context),
                ),
                _presencePill(
                  context,
                  'Active Sessions: ${_presence!['activeSessionsCount'] ?? 0}',
                  const Color(0xFF0284C7),
                ),
              ],
            ),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 6),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _userSearchController,
                  decoration: const InputDecoration(
                    hintText: 'Search name, email, or ID...',
                  ),
                  onSubmitted: (_) {
                    setState(() => _usersPage = 1);
                    _loadActiveModule();
                  },
                ),
              ),
              const SizedBox(width: 8),
              ElevatedButton(
                style: ElevatedButton.styleFrom(
                  minimumSize: const Size(88, 48),
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                ),
                onPressed: () {
                  setState(() => _usersPage = 1);
                  _loadActiveModule();
                },
                child: const Text('Search'),
              ),
            ],
          ),
        ),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Row(
            children: [
              DropdownButton<String>(
                value: _usersRoleFilter,
                items: const [
                  DropdownMenuItem(value: 'ALL', child: Text('Role: All')),
                  DropdownMenuItem(value: 'USER', child: Text('USER')),
                  DropdownMenuItem(value: 'ADMIN', child: Text('ADMIN')),
                  DropdownMenuItem(
                    value: 'OPERATIONS_ADMIN',
                    child: Text('OPERATIONS_ADMIN'),
                  ),
                  DropdownMenuItem(
                    value: 'FINANCE_ADMIN',
                    child: Text('FINANCE_ADMIN'),
                  ),
                  DropdownMenuItem(
                    value: 'SUPPORT_ADMIN',
                    child: Text('SUPPORT_ADMIN'),
                  ),
                  DropdownMenuItem(
                    value: 'SUPER_ADMIN',
                    child: Text('SUPER_ADMIN'),
                  ),
                ],
                onChanged: (v) {
                  if (v == null) return;
                  setState(() {
                    _usersRoleFilter = v;
                    _usersPage = 1;
                  });
                  _loadActiveModule();
                },
              ),
              const SizedBox(width: 12),
              DropdownButton<String>(
                value: _usersStatusFilter,
                items: const [
                  DropdownMenuItem(value: 'ALL', child: Text('Status: All')),
                  DropdownMenuItem(value: 'ACTIVE', child: Text('ACTIVE')),
                  DropdownMenuItem(
                    value: 'SUSPENDED',
                    child: Text('SUSPENDED'),
                  ),
                ],
                onChanged: (v) {
                  if (v == null) return;
                  setState(() {
                    _usersStatusFilter = v;
                    _usersPage = 1;
                  });
                  _loadActiveModule();
                },
              ),
            ],
          ),
        ),
        Expanded(
          child: _users.isEmpty
              ? const Center(child: Text('No users found'))
              : ListView.builder(
                  itemCount: _users.length,
                  itemBuilder: (ctx, i) {
                    final u = _users[i];
                    return Card(
                      color: AppColors.surfaceCardColor(context),
                      margin: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 6,
                      ),
                      child: ListTile(
                        onTap: () => _showUserDetailSheet(
                          context,
                          u.id,
                          canManage,
                        ),
                        title: Text(
                          u.fullName ?? u.email,
                          style: TextStyle(color: AppColors.textColor(context)),
                        ),
                        subtitle: Text(
                          '${u.email} • ${u.role} • ${u.isActive ? "ACTIVE" : "SUSPENDED"}${_presence != null ? (onlineIds.contains(u.id) ? " • ONLINE" : " • OFFLINE") : ""}',
                          style: TextStyle(
                            fontSize: 12,
                            color: AppColors.textSecondaryColor(context),
                          ),
                        ),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (canManage)
                              IconButton(
                                icon: Icon(
                                  u.isActive
                                      ? Icons.block_rounded
                                      : Icons.check_circle_rounded,
                                  color: u.isActive
                                      ? AppColors.error
                                      : AppColors.primaryColor(context),
                                ),
                                onPressed: () async {
                                  final ok = await _confirm(
                                    context,
                                    u.isActive
                                        ? 'Suspend User'
                                        : 'Reactivate User',
                                    '${u.isActive ? "Suspend" : "Reactivate"} ${u.email}?',
                                  );
                                  if (ok) {
                                    try {
                                      await _service.updateUserStatus(
                                        u.id,
                                        !u.isActive,
                                      );
                                      _showSnack(
                                        'Updated account status for ${u.email}',
                                      );
                                      _loadActiveModule();
                                    } catch (e) {
                                      _showSnack(e.toString());
                                    }
                                  }
                                },
                              ),
                            if (canRole)
                              PopupMenuButton<String>(
                                onSelected: (role) async {
                                  final ok = await _confirm(
                                    context,
                                    'Change Role',
                                    'Assign $role to ${u.email}?',
                                  );
                                  if (ok) {
                                    try {
                                      await _service.updateUserRole(
                                        u.id,
                                        role,
                                      );
                                      _showSnack(
                                        'Updated role for ${u.email} to $role',
                                      );
                                      _loadActiveModule();
                                    } catch (e) {
                                      _showSnack(e.toString());
                                    }
                                  }
                                },
                                itemBuilder: (_) => const [
                                  PopupMenuItem(
                                    value: 'USER',
                                    child: Text('USER'),
                                  ),
                                  PopupMenuItem(
                                    value: 'ADMIN',
                                    child: Text('ADMIN'),
                                  ),
                                  PopupMenuItem(
                                    value: 'SUPPORT_ADMIN',
                                    child: Text('SUPPORT_ADMIN'),
                                  ),
                                  PopupMenuItem(
                                    value: 'FINANCE_ADMIN',
                                    child: Text('FINANCE_ADMIN'),
                                  ),
                                  PopupMenuItem(
                                    value: 'OPERATIONS_ADMIN',
                                    child: Text('OPERATIONS_ADMIN'),
                                  ),
                                  PopupMenuItem(
                                    value: 'SUPER_ADMIN',
                                    child: Text('SUPER_ADMIN'),
                                  ),
                                ],
                              ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              TextButton(
                onPressed: _usersPage > 1
                    ? () {
                        setState(() => _usersPage--);
                        _loadActiveModule();
                      }
                    : null,
                child: const Text('Previous'),
              ),
              Text('Page $_usersPage'),
              TextButton(
                onPressed: _users.length >= 20
                    ? () {
                        setState(() => _usersPage++);
                        _loadActiveModule();
                      }
                    : null,
                child: const Text('Next'),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Future<void> _showUserDetailSheet(
    BuildContext context,
    String userId,
    bool canManage,
  ) async {
    Map<String, dynamic>? detail;
    try {
      detail = await _service.getUserDetail(userId);
    } catch (e) {
      _showSnack(e.toString());
      return;
    }
    if (!context.mounted) return;
    final opStats = detail['operationStats'] as Map<String, dynamic>? ?? {};
    final deletionRequested = detail['deletionRequested'] == true;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              detail?['fullName']?.toString() ??
                  detail?['email']?.toString() ??
                  'User Details',
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 4),
            Text('${detail?['email']} • ${detail?['role']}'),
            const SizedBox(height: 12),
            Text(
              'Plan: ${detail?['storagePlan']} (${detail?['subscriptionStatus']}) • Documents: ${detail?['documentCount'] ?? 0}',
            ),
            Text(
              'AI Used Today: ${detail?['aiRequestsToday'] ?? 0} • Completed Ops: ${opStats['completed'] ?? 0} • Failed Ops: ${opStats['failed'] ?? 0}',
            ),
            if (deletionRequested && canManage) ...[
              const SizedBox(height: 12),
              Text(
                'Deletion Request: ${detail?['deletionReason'] ?? 'Requested by user'}',
                style: TextStyle(color: AppColors.error),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  OutlinedButton(
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(110, 44),
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                    ),
                    onPressed: () async {
                      try {
                        await _service.handleUserDeletionRequest(
                          userId,
                          'CLEAR_REQUEST',
                        );
                        if (ctx.mounted) Navigator.of(ctx).pop();
                        _showSnack('Deletion request cleared.');
                        _loadActiveModule();
                      } catch (e) {
                        _showSnack(e.toString());
                      }
                    },
                    child: const Text('Clear Request'),
                  ),
                  ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      minimumSize: const Size(140, 44),
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                    ),
                    onPressed: () async {
                      try {
                        await _service.handleUserDeletionRequest(
                          userId,
                          'APPROVE_DEACTIVATE',
                        );
                        if (ctx.mounted) Navigator.of(ctx).pop();
                        _showSnack('User deactivated per deletion request.');
                        _loadActiveModule();
                      } catch (e) {
                        _showSnack(e.toString());
                      }
                    },
                    child: const Text('Approve & Deactivate'),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildSubscriptions(BuildContext context, UserModel user) {
    final s = _subscriptions?['summary'] as Map<String, dynamic>? ?? {};
    final txs = _subscriptions?['transactions'] as List<dynamic>? ?? [];
    final subscribedUsers =
        _subscriptions?['subscribedUsers'] as List<dynamic>? ?? [];
    final canManage = user.hasAdminPermission('SUBSCRIPTIONS_MANAGE');
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        _kpiCard(
          context,
          'Active / Free',
          '${s['activeCount'] ?? 0} / ${s['freeCount'] ?? 0}',
          'Expired: ${s['expiredCount'] ?? 0} • Cancelled: ${s['cancelledCount'] ?? 0}',
        ),
        if (subscribedUsers.isNotEmpty) ...[
          const SizedBox(height: 16),
          Text(
            'Subscribed Accounts',
            style: TextStyle(
              fontWeight: FontWeight.bold,
              color: AppColors.textColor(context),
            ),
          ),
          const SizedBox(height: 8),
          ...subscribedUsers.map(
            (u) => Card(
              color: AppColors.surfaceCardColor(context),
              child: ListTile(
                title: Text(u['email']?.toString() ?? ''),
                subtitle: Text(
                  '${u['storagePlan']} • ${u['subscriptionStatus']}',
                ),
                trailing: canManage
                    ? TextButton(
                        onPressed: () =>
                            _showManageSubscriptionDialog(context, u),
                        child: const Text('Adjust'),
                      )
                    : null,
              ),
            ),
          ),
        ],
        const SizedBox(height: 16),
        ...txs.map(
          (t) => Card(
            color: AppColors.surfaceCardColor(context),
            child: ListTile(
              title: Text(
                '${t['planName']} (${t['status']})',
                style: TextStyle(color: AppColors.textColor(context)),
              ),
              subtitle: Text(
                '₹${((t['amount'] as num? ?? 0) / 100).toStringAsFixed(2)}',
                style: TextStyle(color: AppColors.textSecondaryColor(context)),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Future<void> _showManageSubscriptionDialog(
    BuildContext context,
    dynamic u,
  ) async {
    String plan = u['storagePlan']?.toString() == 'SUBSCRIPTION'
        ? 'SUBSCRIPTION'
        : 'FREE';
    String status = u['subscriptionStatus']?.toString() ?? 'FREE';
    String reason = '';
    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialog) => AlertDialog(
          title: Text('Subscription: ${u['email']}'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              DropdownButtonFormField<String>(
                initialValue: plan,
                items: const [
                  DropdownMenuItem(value: 'FREE', child: Text('FREE')),
                  DropdownMenuItem(
                    value: 'SUBSCRIPTION',
                    child: Text('SUBSCRIPTION'),
                  ),
                ],
                onChanged: (v) {
                  if (v != null) setDialog(() => plan = v);
                },
              ),
              const SizedBox(height: 8),
              DropdownButtonFormField<String>(
                initialValue: status,
                items: const [
                  DropdownMenuItem(value: 'FREE', child: Text('FREE')),
                  DropdownMenuItem(value: 'ACTIVE', child: Text('ACTIVE')),
                  DropdownMenuItem(
                    value: 'CANCELLED',
                    child: Text('CANCELLED'),
                  ),
                  DropdownMenuItem(value: 'EXPIRED', child: Text('EXPIRED')),
                ],
                onChanged: (v) {
                  if (v != null) setDialog(() => status = v);
                },
              ),
              const SizedBox(height: 8),
              TextField(
                onChanged: (v) => reason = v,
                decoration: const InputDecoration(
                  hintText: 'Audit reason (min 3 chars)',
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              onPressed: () async {
                if (reason.trim().length < 3) {
                  _showSnack('Provide an audit reason (min 3 characters).');
                  return;
                }
                try {
                  await _service.updateUserSubscription(
                    u['id'].toString(),
                    storagePlan: plan,
                    subscriptionStatus: status,
                    durationDays: plan == 'SUBSCRIPTION' ? 30 : null,
                    reason: reason.trim(),
                  );
                  if (ctx.mounted) Navigator.of(ctx).pop();
                  _showSnack('Subscription updated.');
                  _loadActiveModule();
                } catch (e) {
                  _showSnack(e.toString());
                }
              },
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPayments(BuildContext context, UserModel user) {
    final s = _payments?['summary'] as Map<String, dynamic>? ?? {};
    final items = _payments?['items'] as List<dynamic>? ?? [];
    final canRefund = user.hasAdminPermission('PAYMENTS_REFUND');
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        _kpiCard(
          context,
          'Verified Revenue',
          '₹${((s['totalCapturedPaise'] as num? ?? 0) / 100).toStringAsFixed(2)}',
          'Captured: ${s['capturedCount'] ?? 0} • Failed: ${s['failedCount'] ?? 0} • Refunded: ${s['refundedCount'] ?? 0}',
        ),
        const SizedBox(height: 12),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: ['ALL', 'CAPTURED', 'FAILED', 'REFUNDED'].map((st) {
              return Padding(
                padding: const EdgeInsets.only(right: 8),
                child: ChoiceChip(
                  label: Text(st),
                  selected: _paymentsStatusFilter == st,
                  onSelected: (_) {
                    if (_paymentsStatusFilter != st) {
                      setState(() => _paymentsStatusFilter = st);
                      _loadActiveModule();
                    }
                  },
                ),
              );
            }).toList(),
          ),
        ),
        const SizedBox(height: 12),
        if (items.isEmpty)
          const Center(
            child: Padding(
              padding: EdgeInsets.all(24),
              child: Text('No Razorpay transactions found'),
            ),
          )
        else
          ...items.map(
            (p) => Card(
              color: AppColors.surfaceCardColor(context),
              child: ListTile(
                title: Text(
                  '${p['orderId']} (${p['status']})',
                  style: TextStyle(
                    color: AppColors.textColor(context),
                    fontSize: 13,
                  ),
                ),
                subtitle: Text(
                  '₹${((p['amount'] as num? ?? 0) / 100).toStringAsFixed(2)}',
                  style: TextStyle(
                    color: AppColors.textSecondaryColor(context),
                  ),
                ),
                trailing:
                    canRefund &&
                        p['status'] == 'CAPTURED' &&
                        p['paymentId'] != null
                    ? TextButton(
                        onPressed: () async {
                          final ok = await _confirm(
                            context,
                            'Confirm Refund',
                            'Refund ${p['orderId']} via Razorpay?',
                          );
                          if (ok) {
                            try {
                              await _service.refundPayment(
                                p['id'].toString(),
                                'Admin refund',
                              );
                              _showSnack('Refund processed.');
                              _loadActiveModule();
                            } catch (e) {
                              _showSnack(e.toString());
                            }
                          }
                        },
                        child: const Text(
                          'Refund',
                          style: TextStyle(color: Colors.redAccent),
                        ),
                      )
                    : null,
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildAiUsage(BuildContext context) {
    final ol = _aiData?['ollama'] as Map<String, dynamic>? ?? {};
    final m = _aiData?['metrics'] as Map<String, dynamic>? ?? {};
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        _kpiCard(
          context,
          'Ollama / Qwen',
          ol['isOnline'] == true ? 'ONLINE' : 'OFFLINE',
          'Model: ${_aiData?['configuredModel'] ?? 'N/A'} • Latency: ${ol['latencyMs'] ?? 'N/A'}ms',
        ),
        const SizedBox(height: 12),
        _kpiCard(
          context,
          'Requests',
          '${m['totalRequests'] ?? 0}',
          'Daily: ${m['dailyRequests'] ?? 0} • Monthly: ${m['monthlyRequests'] ?? 0} • Failed: ${m['failedRequests'] ?? 0}',
        ),
        const SizedBox(height: 12),
        _kpiCard(
          context,
          'Cloud AI Consent',
          '${m['consentedUsers'] ?? 0} granted',
          '${m['nonConsentedUsers'] ?? 0} not consented',
        ),
      ],
    );
  }

  Widget _buildDocuments(BuildContext context) {
    final ops = _docAnalytics?['operationsByTool'] as List<dynamic>? ?? [];
    if (ops.isEmpty)
      return const Center(child: Text('No document operations logged yet'));
    return ListView.builder(
      padding: const EdgeInsets.all(16),
      itemCount: ops.length,
      itemBuilder: (ctx, i) {
        final o = ops[i];
        return Card(
          color: AppColors.surfaceCardColor(context),
          child: ListTile(
            title: Text(
              o['tool'].toString(),
              style: TextStyle(color: AppColors.textColor(context)),
            ),
            subtitle: Text(
              'Success: ${o['success']} • Failed: ${o['failed']} • Avg: ${o['avgDurationMs'] ?? 'N/A'}ms',
              style: TextStyle(color: AppColors.textSecondaryColor(context)),
            ),
          ),
        );
      },
    );
  }

  Widget _buildStorage(BuildContext context) {
    final t = _storageData?['totals'] as Map<String, dynamic>? ?? {};
    final svc = _storageData?['service'] as Map<String, dynamic>? ?? {};
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        _kpiCard(
          context,
          'Total Storage Used',
          _formatBytes((t['totalDocumentBytes'] as num?)?.toInt() ?? 0),
          '${t['totalDocuments'] ?? 0} documents',
        ),
        const SizedBox(height: 12),
        _kpiCard(
          context,
          'Storage Driver',
          svc['driver']?.toString().toUpperCase() ?? 'UNKNOWN',
          'Region: ${svc['region'] ?? 'N/A'} • S3 Reachable: ${svc['reachable'] ?? 'N/A'}',
        ),
      ],
    );
  }

  Widget _buildNotifications(BuildContext context, UserModel user) {
    final canManage = user.hasAdminPermission('NOTIFICATIONS_MANAGE');
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        if (canManage)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: ElevatedButton.icon(
              icon: const Icon(Icons.campaign_rounded),
              label: const Text('Create Announcement'),
              onPressed: () => _showCreateAnnouncementDialog(context),
            ),
          ),
        if (_notifications.isEmpty)
          const Center(child: Text('No announcements yet'))
        else
          ..._notifications.map(
            (n) => Card(
              color: AppColors.surfaceCardColor(context),
              child: ListTile(
                title: Text(
                  '${n['title']} (${n['status']})',
                  style: TextStyle(color: AppColors.textColor(context)),
                ),
                subtitle: Text(
                  n['message']?.toString() ?? '',
                  style: TextStyle(
                    color: AppColors.textSecondaryColor(context),
                  ),
                ),
                trailing: canManage
                    ? Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (n['status'] != 'PUBLISHED')
                            TextButton(
                              onPressed: () async {
                                final ok = await _confirm(
                                  context,
                                  'Publish',
                                  'Publish announcement to all active users?',
                                );
                                if (ok) {
                                  try {
                                    await _service.publishAnnouncement(
                                      n['id'].toString(),
                                    );
                                    _showSnack('Announcement published.');
                                    _loadActiveModule();
                                  } catch (e) {
                                    _showSnack(e.toString());
                                  }
                                }
                              },
                              child: const Text('Publish'),
                            ),
                          IconButton(
                            icon: Icon(
                              Icons.delete_outline_rounded,
                              color: AppColors.error,
                            ),
                            onPressed: () async {
                              final ok = await _confirm(
                                context,
                                'Delete Announcement',
                                'Permanently delete this announcement?',
                              );
                              if (ok) {
                                try {
                                  await _service.deleteAnnouncement(
                                    n['id'].toString(),
                                  );
                                  _showSnack('Announcement deleted.');
                                  _loadActiveModule();
                                } catch (e) {
                                  _showSnack(e.toString());
                                }
                              }
                            },
                          ),
                        ],
                      )
                    : null,
              ),
            ),
          ),
      ],
    );
  }

  Future<void> _showCreateAnnouncementDialog(BuildContext context) async {
    String title = '';
    String message = '';
    String category = 'GENERAL';
    String severity = 'INFO';
    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialog) => AlertDialog(
          title: const Text('Create Announcement'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  onChanged: (v) => title = v,
                  decoration: const InputDecoration(hintText: 'Title'),
                ),
                const SizedBox(height: 8),
                DropdownButtonFormField<String>(
                  initialValue: category,
                  items: const [
                    DropdownMenuItem(value: 'GENERAL', child: Text('GENERAL')),
                    DropdownMenuItem(
                      value: 'MAINTENANCE',
                      child: Text('MAINTENANCE'),
                    ),
                    DropdownMenuItem(value: 'FEATURE', child: Text('FEATURE')),
                    DropdownMenuItem(
                      value: 'SECURITY',
                      child: Text('SECURITY'),
                    ),
                  ],
                  onChanged: (v) {
                    if (v != null) setDialog(() => category = v);
                  },
                ),
                const SizedBox(height: 8),
                DropdownButtonFormField<String>(
                  initialValue: severity,
                  items: const [
                    DropdownMenuItem(value: 'INFO', child: Text('INFO')),
                    DropdownMenuItem(value: 'WARNING', child: Text('WARNING')),
                    DropdownMenuItem(
                      value: 'CRITICAL',
                      child: Text('CRITICAL'),
                    ),
                  ],
                  onChanged: (v) {
                    if (v != null) setDialog(() => severity = v);
                  },
                ),
                const SizedBox(height: 8),
                TextField(
                  onChanged: (v) => message = v,
                  maxLines: 3,
                  decoration: const InputDecoration(hintText: 'Message'),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              onPressed: () async {
                if (title.trim().length < 2 || message.trim().length < 2) {
                  _showSnack('Title and message must be at least 2 characters.');
                  return;
                }
                try {
                  await _service.createAnnouncement(
                    title: title.trim(),
                    message: message.trim(),
                    category: category,
                    severity: severity,
                  );
                  if (ctx.mounted) Navigator.of(ctx).pop();
                  _showSnack('Announcement draft created.');
                  _loadActiveModule();
                } catch (e) {
                  _showSnack(e.toString());
                }
              },
              child: const Text('Save Draft'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSupport(BuildContext context, UserModel user) {
    final canManage = user.hasAdminPermission('SUPPORT_MANAGE');
    return Column(
      children: [
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
          child: Row(
            children: ['ALL', 'OPEN', 'IN_PROGRESS', 'RESOLVED', 'CLOSED']
                .map((st) {
                  return Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: ChoiceChip(
                      label: Text(st),
                      selected: _supportStatusFilter == st,
                      onSelected: (_) {
                        if (_supportStatusFilter != st) {
                          setState(() => _supportStatusFilter = st);
                          _loadActiveModule();
                        }
                      },
                    ),
                  );
                })
                .toList(),
          ),
        ),
        Expanded(
          child: _tickets.isEmpty
              ? const Center(child: Text('No support tickets found'))
              : ListView.builder(
                  padding: const EdgeInsets.all(16),
                  itemCount: _tickets.length,
                  itemBuilder: (ctx, i) {
                    final t = _tickets[i];
                    return Card(
                      color: AppColors.surfaceCardColor(context),
                      child: ListTile(
                        onTap: () => _openSupportTicketSheet(
                          context,
                          t['id'].toString(),
                          canManage,
                        ),
                        title: Text(
                          t['subject']?.toString() ?? '',
                          style: TextStyle(color: AppColors.textColor(context)),
                        ),
                        subtitle: Text(
                          '${t['userEmail']} • ${t['status']} • ${t['priority']}',
                          style: TextStyle(
                            color: AppColors.textSecondaryColor(context),
                          ),
                        ),
                        trailing: const Icon(Icons.chevron_right_rounded),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }

  Future<void> _openSupportTicketSheet(
    BuildContext context,
    String ticketId,
    bool canManage,
  ) async {
    Map<String, dynamic> ticket;
    try {
      ticket = await _service.getSupportTicketDetail(ticketId);
    } catch (e) {
      _showSnack(e.toString());
      return;
    }
    if (!context.mounted) return;
    String replyText = '';
    int replyResetKey = 0;
    bool isInternal = false;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheet) {
          final messages = (ticket['messages'] as List<dynamic>? ?? []);
          return Padding(
            padding: EdgeInsets.fromLTRB(
              16,
              16,
              16,
              MediaQuery.of(ctx).viewInsets.bottom + 16,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Expanded(
                      child: Text(
                        ticket['subject']?.toString() ?? 'Support Ticket',
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                    if (canManage)
                      DropdownButton<String>(
                        value: ticket['status']?.toString() ?? 'OPEN',
                        items: const [
                          DropdownMenuItem(value: 'OPEN', child: Text('OPEN')),
                          DropdownMenuItem(
                            value: 'IN_PROGRESS',
                            child: Text('IN_PROGRESS'),
                          ),
                          DropdownMenuItem(
                            value: 'RESOLVED',
                            child: Text('RESOLVED'),
                          ),
                          DropdownMenuItem(
                            value: 'CLOSED',
                            child: Text('CLOSED'),
                          ),
                        ],
                        onChanged: (nextStatus) async {
                          if (nextStatus == null) return;
                          try {
                            await _service.updateSupportTicket(
                              ticketId,
                              status: nextStatus,
                            );
                            final refreshed = await _service
                                .getSupportTicketDetail(ticketId);
                            setSheet(() => ticket = refreshed);
                            _loadActiveModule();
                          } catch (e) {
                            _showSnack(e.toString());
                          }
                        },
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 220),
                  child: ListView(
                    shrinkWrap: true,
                    children: messages
                        .map(
                          (m) => Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: Card(
                              child: Padding(
                                padding: const EdgeInsets.all(10),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      '${m['senderRole']}${m['isInternalNote'] == true ? ' (Internal)' : ''}',
                                      style: const TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.bold,
                                      ),
                                    ),
                                    const SizedBox(height: 4),
                                    Text(m['message']?.toString() ?? ''),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        )
                        .toList(),
                  ),
                ),
                if (canManage) ...[
                  const SizedBox(height: 8),
                  TextFormField(
                    key: ValueKey('ticket_reply_$replyResetKey'),
                    initialValue: '',
                    onChanged: (v) => replyText = v,
                    decoration: const InputDecoration(
                      hintText: 'Write a reply...',
                    ),
                  ),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Row(
                        children: [
                          Checkbox(
                            value: isInternal,
                            onChanged: (v) =>
                                setSheet(() => isInternal = v == true),
                          ),
                          const Text('Internal note'),
                        ],
                      ),
                      ElevatedButton(
                        style: ElevatedButton.styleFrom(
                          minimumSize: const Size(96, 44),
                        ),
                        onPressed: () async {
                          if (replyText.trim().isEmpty) return;
                          try {
                            await _service.replySupportTicket(
                              ticketId,
                              replyText.trim(),
                              isInternalNote: isInternal,
                            );
                            replyText = '';
                            final refreshed = await _service
                                .getSupportTicketDetail(ticketId);
                            setSheet(() {
                              ticket = refreshed;
                              replyResetKey += 1;
                            });
                            _loadActiveModule();
                          } catch (e) {
                            _showSnack(e.toString());
                          }
                        },
                        child: const Text('Reply'),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _buildSystemHealth(BuildContext context) {
    final services = _healthData?['services'] as List<dynamic>? ?? [];
    if (services.isEmpty)
      return const Center(child: Text('Health telemetry unavailable'));
    return ListView.builder(
      padding: const EdgeInsets.all(16),
      itemCount: services.length,
      itemBuilder: (ctx, i) {
        final svc = services[i];
        return Card(
          color: AppColors.surfaceCardColor(context),
          child: ListTile(
            title: Text(
              svc['name']?.toString() ?? '',
              style: TextStyle(color: AppColors.textColor(context)),
            ),
            subtitle: Text(
              svc['details']?.toString() ?? '',
              style: TextStyle(color: AppColors.textSecondaryColor(context)),
            ),
            trailing: Text(
              svc['status']?.toString() ?? 'UNKNOWN',
              style: TextStyle(
                fontWeight: FontWeight.bold,
                color: AppColors.primaryColor(context),
              ),
            ),
          ),
        );
      },
    );
  }

  List<String> _baselinePermissionsForRole(String role) {
    final rolesList = _rolesData?['roles'] as List<dynamic>? ?? [];
    for (final entry in rolesList) {
      if (entry is Map &&
          entry['role']?.toString().toUpperCase() == role.toUpperCase()) {
        return (entry['permissions'] as List<dynamic>? ?? [])
            .map((e) => e.toString())
            .toList();
      }
    }
    switch (role.toUpperCase()) {
      case 'ADMIN':
      case 'OPERATIONS_ADMIN':
        return const [
          'DASHBOARD_VIEW',
          'USERS_VIEW',
          'USERS_MANAGE',
          'AI_VIEW',
          'AI_MANAGE',
          'DOCUMENTS_VIEW',
          'STORAGE_VIEW',
          'NOTIFICATIONS_VIEW',
          'NOTIFICATIONS_MANAGE',
          'SYSTEM_HEALTH_VIEW',
          'AUDIT_LOGS_VIEW',
          'SETTINGS_SELF_MANAGE',
        ];
      case 'FINANCE_ADMIN':
        return const [
          'DASHBOARD_VIEW',
          'SUBSCRIPTIONS_VIEW',
          'SUBSCRIPTIONS_MANAGE',
          'PAYMENTS_VIEW',
          'PAYMENTS_REFUND',
          'AUDIT_LOGS_VIEW',
          'SETTINGS_SELF_MANAGE',
        ];
      case 'SUPPORT_ADMIN':
        return const [
          'DASHBOARD_VIEW',
          'USERS_VIEW',
          'SUPPORT_VIEW',
          'SUPPORT_MANAGE',
          'NOTIFICATIONS_VIEW',
          'SYSTEM_HEALTH_VIEW',
          'SETTINGS_SELF_MANAGE',
        ];
      default:
        return const [];
    }
  }

  Widget _buildRoles(BuildContext context, UserModel user) {
    final rolesList = _rolesData?['roles'] as List<dynamic>? ?? [];
    final canManageRoles =
        user.isSuperAdmin && user.hasAdminPermission('ROLES_MANAGE');

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        if (canManageRoles)
          Padding(
            padding: const EdgeInsets.only(bottom: 14),
            child: Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                ElevatedButton.icon(
                  key: const Key('promote_user_to_admin_button'),
                  icon: const Icon(Icons.upgrade_rounded),
                  label: const Text('Promote Existing User'),
                  onPressed: () => _showPromoteUserDialog(context),
                ),
                OutlinedButton.icon(
                  icon: const Icon(Icons.person_add_alt_1_rounded),
                  label: const Text('Create Administrator'),
                  onPressed: () => _showCreateAdminDialog(context),
                ),
              ],
            ),
          ),
        Text(
          'Administrators (${_adminUsers.length})',
          style: TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.bold,
            color: AppColors.textColor(context),
          ),
        ),
        const SizedBox(height: 8),
        if (_adminUsers.isEmpty)
          Card(
            color: AppColors.surfaceCardColor(context),
            child: const Padding(
              padding: EdgeInsets.all(16),
              child: Text('No administrator accounts loaded.'),
            ),
          )
        else
          ..._adminUsers.map((admin) {
            final isSuper =
                admin.role.toUpperCase() == 'SUPER_ADMIN' ||
                admin.role.toUpperCase() == 'MAIN_ADMIN';
            return Card(
              color: AppColors.surfaceCardColor(context),
              child: ListTile(
                title: Text(
                  admin.fullName?.isNotEmpty == true
                      ? admin.fullName!
                      : admin.email,
                  style: TextStyle(
                    color: AppColors.textColor(context),
                    fontWeight: FontWeight.w600,
                  ),
                ),
                subtitle: Text(
                  '${admin.email} • ${admin.role}${admin.useCustomPermissions ? " (Restricted)" : ""}${admin.isActive ? "" : " • INACTIVE"}',
                  style: TextStyle(
                    fontSize: 12,
                    color: AppColors.textSecondaryColor(context),
                  ),
                ),
                trailing: (canManageRoles && !isSuper)
                    ? Wrap(
                        spacing: 2,
                        children: [
                          TextButton(
                            onPressed: () =>
                                _showEditAdminDetailsDialog(context, admin),
                            child: const Text('Edit'),
                          ),
                          TextButton(
                            onPressed: () =>
                                _showEditPermissionsDialog(context, admin),
                            child: const Text('Permissions'),
                          ),
                          TextButton(
                            key: Key('revoke_admin_${admin.id}'),
                            onPressed: () async {
                              final ok = await _confirm(
                                context,
                                'Revoke Admin Access',
                                'Revoke ${admin.role} privileges for ${admin.email} and revert to USER?',
                              );
                              if (!ok) return;
                              try {
                                await _service.updateUserRole(
                                  admin.id,
                                  'USER',
                                );
                                _showSnack(
                                  'Revoked admin privileges for ${admin.email}.',
                                );
                                _loadActiveModule();
                              } catch (e) {
                                _showSnack(e.toString());
                              }
                            },
                            child: Text(
                              'Revoke',
                              style: TextStyle(color: AppColors.error),
                            ),
                          ),
                        ],
                      )
                    : null,
              ),
            );
          }),
        const SizedBox(height: 16),
        Text(
          'Role Permission Matrix',
          style: TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.bold,
            color: AppColors.textColor(context),
          ),
        ),
        const SizedBox(height: 8),
        if (rolesList.isEmpty)
          Card(
            color: AppColors.surfaceCardColor(context),
            child: const Padding(
              padding: EdgeInsets.all(16),
              child: Text('No role matrix data available.'),
            ),
          )
        else
          ...rolesList.map((r) {
            final roleMap = r as Map<String, dynamic>;
            final perms = (roleMap['permissions'] as List<dynamic>? ?? [])
                .map((e) => e.toString())
                .toList();
            return Card(
              color: AppColors.surfaceCardColor(context),
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${roleMap['label'] ?? roleMap['role']} (${roleMap['role']})',
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        color: AppColors.primaryColor(context),
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      roleMap['description']?.toString() ?? '',
                      style: TextStyle(
                        fontSize: 12,
                        color: AppColors.textSecondaryColor(context),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: perms
                          .map(
                            (p) => Chip(
                              label: Text(
                                p,
                                style: const TextStyle(fontSize: 10),
                              ),
                              visualDensity: VisualDensity.compact,
                            ),
                          )
                          .toList(),
                    ),
                  ],
                ),
              ),
            );
          }),
      ],
    );
  }

  Future<void> _showPromoteUserDialog(BuildContext context) async {
    await showDialog<void>(
      context: context,
      builder: (_) => _PromoteUserDialog(
        service: _service,
        confirmDialog: _confirm,
        showSnack: _showSnack,
        onPromoted: _loadActiveModule,
      ),
    );
  }

  Future<void> _showCreateAdminDialog(BuildContext context) async {
    final nameCtrl = TextEditingController();
    final emailCtrl = TextEditingController();
    final passwordCtrl = TextEditingController();
    String selectedRole = 'OPERATIONS_ADMIN';
    var selectedPerms = Set<String>.from(
      _baselinePermissionsForRole(selectedRole),
    );
    bool submitting = false;
    String? formError;

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          final roleBaseline = _baselinePermissionsForRole(selectedRole);
          return AlertDialog(
            title: const Text('Create Administrator'),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  TextField(
                    controller: nameCtrl,
                    decoration: const InputDecoration(labelText: 'Full Name'),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: emailCtrl,
                    keyboardType: TextInputType.emailAddress,
                    decoration: const InputDecoration(
                      labelText: 'Email Address',
                    ),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: passwordCtrl,
                    obscureText: true,
                    decoration: const InputDecoration(
                      labelText: 'Initial Password (min 8 chars)',
                    ),
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String>(
                    initialValue: selectedRole,
                    decoration: const InputDecoration(labelText: 'Admin Role'),
                    items: const [
                      DropdownMenuItem(
                        value: 'ADMIN',
                        child: Text('ADMIN'),
                      ),
                      DropdownMenuItem(
                        value: 'OPERATIONS_ADMIN',
                        child: Text('OPERATIONS_ADMIN'),
                      ),
                      DropdownMenuItem(
                        value: 'FINANCE_ADMIN',
                        child: Text('FINANCE_ADMIN'),
                      ),
                      DropdownMenuItem(
                        value: 'SUPPORT_ADMIN',
                        child: Text('SUPPORT_ADMIN'),
                      ),
                    ],
                    onChanged: (val) {
                      if (val != null) {
                        setDialogState(() {
                          selectedRole = val;
                          selectedPerms = Set<String>.from(
                            _baselinePermissionsForRole(val),
                          );
                        });
                      }
                    },
                  ),
                  const SizedBox(height: 12),
                  const Text(
                    'Restricted Permissions (within role baseline)',
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 6),
                  ...roleBaseline.map(
                    (perm) => CheckboxListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      title: Text(perm, style: const TextStyle(fontSize: 12)),
                      value: selectedPerms.contains(perm),
                      onChanged: (checked) {
                        setDialogState(() {
                          if (checked == true) {
                            selectedPerms.add(perm);
                          } else {
                            selectedPerms.remove(perm);
                          }
                        });
                      },
                    ),
                  ),
                  if (formError != null) ...[
                    const SizedBox(height: 8),
                    Text(
                      formError!,
                      style: TextStyle(color: AppColors.error, fontSize: 12),
                    ),
                  ],
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: submitting ? null : () => Navigator.of(ctx).pop(),
                child: const Text('Cancel'),
              ),
              ElevatedButton(
                onPressed: submitting
                    ? null
                    : () async {
                        final name = nameCtrl.text.trim();
                        final email = emailCtrl.text.trim();
                        final pass = passwordCtrl.text;
                        if (name.length < 2 ||
                            !email.contains('@') ||
                            pass.length < 8) {
                          setDialogState(() {
                            formError = 'Enter valid name, email, and password (8+ chars).';
                          });
                          return;
                        }
                        setDialogState(() {
                          submitting = true;
                          formError = null;
                        });
                        try {
                          await _service.createAdmin(
                            fullName: name,
                            email: email,
                            password: pass,
                            role: selectedRole,
                            permissions: selectedPerms.toList(),
                          );
                          if (ctx.mounted) Navigator.of(ctx).pop();
                          if (!context.mounted) return;
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text(
                                'Created $selectedRole for $email',
                              ),
                            ),
                          );
                          _loadActiveModule();
                        } catch (e) {
                          if (!ctx.mounted) return;
                          setDialogState(() {
                            submitting = false;
                            formError = e.toString();
                          });
                        }
                      },
                child: Text(submitting ? 'Creating...' : 'Create Admin'),
              ),
            ],
          );
        },
      ),
    );
  }

  Future<void> _showEditPermissionsDialog(
    BuildContext context,
    AdminUserItem admin,
  ) async {
    final baseline = _baselinePermissionsForRole(admin.role);
    final selectedPerms = Set<String>.from(
      admin.useCustomPermissions ? admin.customPermissions : baseline,
    );
    bool submitting = false;
    String? formError;

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: Text('Permissions: ${admin.email}'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Role: ${admin.role}',
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 8),
                ...baseline.map(
                  (perm) => CheckboxListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: Text(perm, style: const TextStyle(fontSize: 12)),
                    value: selectedPerms.contains(perm),
                    onChanged: (checked) {
                      setDialogState(() {
                        if (checked == true) {
                          selectedPerms.add(perm);
                        } else {
                          selectedPerms.remove(perm);
                        }
                      });
                    },
                  ),
                ),
                if (formError != null) ...[
                  const SizedBox(height: 8),
                  Text(
                    formError!,
                    style: TextStyle(color: AppColors.error, fontSize: 12),
                  ),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: submitting
                  ? null
                  : () async {
                      setDialogState(() {
                        submitting = true;
                        formError = null;
                      });
                      try {
                        await _service.updateAdminPermissions(
                          admin.id,
                          permissions: baseline,
                          useCustomPermissions: false,
                        );
                        if (ctx.mounted) Navigator.of(ctx).pop();
                        _showSnack(
                          'Reset ${admin.email} to ${admin.role} baseline permissions.',
                        );
                        _loadActiveModule();
                      } catch (e) {
                        if (!ctx.mounted) return;
                        setDialogState(() {
                          submitting = false;
                          formError = e.toString();
                        });
                      }
                    },
              child: const Text('Reset Baseline'),
            ),
            TextButton(
              onPressed: submitting ? null : () => Navigator.of(ctx).pop(),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              onPressed: submitting
                  ? null
                  : () async {
                      setDialogState(() {
                        submitting = true;
                        formError = null;
                      });
                      try {
                        await _service.updateAdminPermissions(
                          admin.id,
                          permissions: selectedPerms.toList(),
                          useCustomPermissions: true,
                        );
                        if (ctx.mounted) Navigator.of(ctx).pop();
                        if (!context.mounted) return;
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text(
                              'Updated permissions for ${admin.email}',
                            ),
                          ),
                        );
                        _loadActiveModule();
                      } catch (e) {
                        if (!ctx.mounted) return;
                        setDialogState(() {
                          submitting = false;
                          formError = e.toString();
                        });
                      }
                    },
              child: Text(submitting ? 'Saving...' : 'Save Permissions'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _showEditAdminDetailsDialog(
    BuildContext context,
    AdminUserItem admin,
  ) async {
    String name = admin.fullName ?? '';
    bool active = admin.isActive;
    bool submitting = false;
    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialog) => AlertDialog(
          title: Text('Edit Admin: ${admin.email}'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextFormField(
                initialValue: name,
                onChanged: (v) => name = v,
                decoration: const InputDecoration(hintText: 'Full Name'),
              ),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Account Active'),
                value: active,
                onChanged: (v) => setDialog(() => active = v == true),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: submitting ? null : () => Navigator.of(ctx).pop(),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              onPressed: submitting
                  ? null
                  : () async {
                      if (name.trim().length < 2) {
                        _showSnack('Full name must be at least 2 characters.');
                        return;
                      }
                      setDialog(() => submitting = true);
                      try {
                        await _service.updateAdminDetails(
                          admin.id,
                          fullName: name.trim(),
                          isActive: active,
                        );
                        if (ctx.mounted) Navigator.of(ctx).pop();
                        _showSnack('Updated administrator ${admin.email}.');
                        _loadActiveModule();
                      } catch (e) {
                        if (ctx.mounted) setDialog(() => submitting = false);
                        _showSnack(e.toString());
                      }
                    },
              child: Text(submitting ? 'Saving...' : 'Save Details'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildAuditLogs(BuildContext context) {
    final bool isEmptyList = _loginHistoryOnly
        ? _loginHistory.isEmpty
        : _auditLogs.isEmpty;
    final int itemCount = _loginHistoryOnly
        ? _loginHistory.length
        : _auditLogs.length;

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
          child: Row(
            children: [
              ChoiceChip(
                label: const Text('All Audit Logs'),
                selected: !_loginHistoryOnly,
                selectedColor: AppColors.emeraldGreen.withValues(alpha: 0.18),
                onSelected: (_) {
                  if (_loginHistoryOnly) {
                    setState(() {
                      _loginHistoryOnly = false;
                      if (_activeModule == 'login_history') {
                        _activeModule = 'audit';
                      }
                    });
                    _loadActiveModule();
                  }
                },
              ),
              const SizedBox(width: 8),
              ChoiceChip(
                label: const Text('Login History'),
                selected: _loginHistoryOnly,
                selectedColor: AppColors.emeraldGreen.withValues(alpha: 0.18),
                onSelected: (_) {
                  if (!_loginHistoryOnly) {
                    setState(() => _loginHistoryOnly = true);
                    _loadActiveModule();
                  }
                },
              ),
            ],
          ),
        ),
        Expanded(
          child: isEmptyList
              ? Center(
                  child: Text(
                    _loginHistoryOnly
                        ? 'No login history recorded'
                        : 'No audit logs recorded',
                    style: TextStyle(
                      color: AppColors.textSecondaryColor(context),
                    ),
                  ),
                )
              : ListView.builder(
                  padding: const EdgeInsets.all(16),
                  itemCount: itemCount,
                  itemBuilder: (ctx, i) {
                    if (_loginHistoryOnly) {
                      final h = _loginHistory[i];
                      final resultLabel = h.failureReason == 'LOGOUT'
                          ? 'LOGOUT'
                          : (h.success ? 'SUCCESS' : (h.failureReason ?? 'FAILED'));
                      return AdminActivityTile(
                        action: h.eventLabel,
                        actorEmail: h.email,
                        actorRole: h.role,
                        result: resultLabel,
                        timestamp: h.createdAt,
                      );
                    }
                    final l = _auditLogs[i];
                    return AdminActivityTile(
                      action: l.action,
                      actorEmail: l.actorEmail,
                      actorRole: l.actorRole,
                      result: l.result,
                      timestamp: l.createdAt,
                    );
                  },
                ),
        ),
      ],
    );
  }

  Widget _buildSettings(BuildContext context, UserModel user) {
    final canManageSystem = user.hasAdminPermission('SETTINGS_SYSTEM_MANAGE');
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        _kpiCard(
          context,
          'Administrator Profile',
          user.email,
          'Role: ${user.role}',
        ),
        const SizedBox(height: 8),
        OutlinedButton.icon(
          icon: const Icon(Icons.sync_rounded),
          label: const Text('Refresh Profile'),
          onPressed: () async {
            await context.read<AuthProvider>().refreshProfile();
            _showSnack('Profile refreshed.');
          },
        ),
        if (canManageSystem) ...[
          const SizedBox(height: 16),
          Text(
            'System Maintenance Banner',
            style: TextStyle(
              fontWeight: FontWeight.bold,
              color: AppColors.textColor(context),
            ),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Enable maintenance banner'),
            value: _maintenanceEnabled,
            onChanged: (v) => setState(() => _maintenanceEnabled = v),
          ),
          TextField(
            controller: _maintenanceMsgCtrl,
            decoration: const InputDecoration(
              hintText: 'Optional maintenance notice...',
            ),
          ),
          const SizedBox(height: 8),
          ElevatedButton(
            onPressed: () async {
              try {
                await _service.updateSystemSettings(
                  maintenanceBannerEnabled: _maintenanceEnabled,
                  maintenanceMessage: _maintenanceMsgCtrl.text,
                );
                _showSnack('System maintenance settings updated.');
              } catch (e) {
                _showSnack(e.toString());
              }
            },
            child: const Text('Save System Settings'),
          ),
        ],
        const SizedBox(height: 16),
        Text(
          'Change Login Email',
          style: TextStyle(
            fontWeight: FontWeight.bold,
            color: AppColors.textColor(context),
          ),
        ),
        const SizedBox(height: 8),
        TextField(
          controller: _settingsEmailCtrl,
          decoration: const InputDecoration(hintText: 'New email'),
        ),
        const SizedBox(height: 8),
        TextField(
          controller: _settingsEmailPassCtrl,
          obscureText: true,
          decoration: const InputDecoration(hintText: 'Current password'),
        ),
        const SizedBox(height: 8),
        ElevatedButton(
          onPressed: () async {
            final messenger = ScaffoldMessenger.of(context);
            try {
              await _service.updateOwnEmail(
                _settingsEmailCtrl.text.trim(),
                _settingsEmailPassCtrl.text,
              );
              if (mounted) {
                messenger.showSnackBar(
                  const SnackBar(content: Text('Email updated')),
                );
              }
            } catch (e) {
              if (mounted) {
                messenger.showSnackBar(SnackBar(content: Text(e.toString())));
              }
            }
          },
          child: const Text('Update Email'),
        ),
        const SizedBox(height: 20),
        Text(
          'Change Password',
          style: TextStyle(
            fontWeight: FontWeight.bold,
            color: AppColors.textColor(context),
          ),
        ),
        const SizedBox(height: 8),
        TextField(
          controller: _settingsCurPassCtrl,
          obscureText: true,
          decoration: const InputDecoration(hintText: 'Current password'),
        ),
        const SizedBox(height: 8),
        TextField(
          controller: _settingsNewPassCtrl,
          obscureText: true,
          decoration: const InputDecoration(
            hintText: 'New password (min 8 chars)',
          ),
        ),
        const SizedBox(height: 8),
        ElevatedButton(
          onPressed: () async {
            final messenger = ScaffoldMessenger.of(context);
            try {
              await _service.updateOwnPassword(
                _settingsCurPassCtrl.text,
                _settingsNewPassCtrl.text,
              );
              if (mounted) {
                messenger.showSnackBar(
                  const SnackBar(content: Text('Password updated')),
                );
              }
            } catch (e) {
              if (mounted) {
                messenger.showSnackBar(SnackBar(content: Text(e.toString())));
              }
            }
          },
          child: const Text('Update Password'),
        ),
      ],
    );
  }

  Future<bool> _confirm(
    BuildContext context,
    String title,
    String message,
  ) async {
    final result = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Confirm'),
          ),
        ],
      ),
    );
    return result == true;
  }
}

class _PromoteUserDialog extends StatefulWidget {
  final AdminApiService service;
  final Future<bool> Function(BuildContext, String, String) confirmDialog;
  final void Function(String) showSnack;
  final VoidCallback onPromoted;

  const _PromoteUserDialog({
    required this.service,
    required this.confirmDialog,
    required this.showSnack,
    required this.onPromoted,
  });

  @override
  State<_PromoteUserDialog> createState() => _PromoteUserDialogState();
}

class _PromoteUserDialogState extends State<_PromoteUserDialog> {
  final TextEditingController _searchCtrl = TextEditingController();
  List<AdminUserItem> _candidates = [];
  bool _loadingUsers = true;
  String? _loadError;
  AdminUserItem? _selectedUser;
  String _targetRole = 'ADMIN';
  bool _submitting = false;

  @override
  void initState() {
    super.initState();
    _fetchCandidates();
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _fetchCandidates() async {
    setState(() {
      _loadingUsers = true;
      _loadError = null;
    });
    try {
      final users = await widget.service.listUsers(
        page: 1,
        limit: 25,
        search: _searchCtrl.text.trim(),
        role: 'USER',
      );
      if (!mounted) return;
      setState(() {
        _candidates = users
            .where((u) => u.role.toUpperCase() == 'USER')
            .toList();
        if (_selectedUser != null &&
            !_candidates.any((u) => u.id == _selectedUser!.id)) {
          _selectedUser = null;
        }
        _loadingUsers = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loadingUsers = false;
        _loadError = e.toString();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Promote Existing User'),
      content: SizedBox(
        width: 380,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      key: const Key('promote_user_search_field'),
                      controller: _searchCtrl,
                      decoration: const InputDecoration(
                        hintText: 'Search registered users by name/email',
                      ),
                      onSubmitted: (_) => _fetchCandidates(),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Search Users',
                    icon: const Icon(Icons.search_rounded),
                    onPressed: _fetchCandidates,
                  ),
                ],
              ),
              const SizedBox(height: 10),
              DropdownButtonFormField<String>(
                initialValue: _targetRole,
                decoration: const InputDecoration(
                  labelText: 'Assign Admin Role',
                ),
                items: const [
                  DropdownMenuItem(value: 'ADMIN', child: Text('ADMIN')),
                  DropdownMenuItem(
                    value: 'OPERATIONS_ADMIN',
                    child: Text('OPERATIONS_ADMIN'),
                  ),
                  DropdownMenuItem(
                    value: 'FINANCE_ADMIN',
                    child: Text('FINANCE_ADMIN'),
                  ),
                  DropdownMenuItem(
                    value: 'SUPPORT_ADMIN',
                    child: Text('SUPPORT_ADMIN'),
                  ),
                ],
                onChanged: (v) {
                  if (v != null) {
                    setState(() => _targetRole = v);
                  }
                },
              ),
              const SizedBox(height: 12),
              if (_loadingUsers)
                const Center(
                  child: Padding(
                    padding: EdgeInsets.all(16),
                    child: CircularProgressIndicator(),
                  ),
                )
              else if (_loadError != null)
                Text(
                  _loadError!,
                  style: TextStyle(color: AppColors.error, fontSize: 12),
                )
              else if (_candidates.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 12),
                  child: Text('No matching normal USER accounts found.'),
                )
              else
                ..._candidates.map((u) {
                  final isSelected = _selectedUser?.id == u.id;
                  return Card(
                    color: isSelected
                        ? AppColors.emeraldGreen.withValues(alpha: 0.14)
                        : AppColors.surfaceCardColor(context),
                    child: ListTile(
                      dense: true,
                      title: Text(
                        u.fullName?.isNotEmpty == true ? u.fullName! : u.email,
                      ),
                      subtitle: Text('${u.email} • ${u.role}'),
                      trailing: isSelected
                          ? Icon(
                              Icons.check_circle_rounded,
                              color: AppColors.primaryColor(context),
                            )
                          : null,
                      onTap: () => setState(() => _selectedUser = u),
                    ),
                  );
                }),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _submitting ? null : () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        ElevatedButton(
          key: const Key('confirm_promote_user_button'),
          onPressed: (_submitting || _selectedUser == null)
              ? null
              : () async {
                  final target = _selectedUser!;
                  final ok = await widget.confirmDialog(
                    context,
                    'Confirm Promotion',
                    'Promote ${target.email} from USER to $_targetRole?',
                  );
                  if (!ok || !mounted) return;
                  setState(() => _submitting = true);
                  try {
                    await widget.service.updateUserRole(target.id, _targetRole);
                    if (mounted) Navigator.of(context).pop();
                    widget.showSnack(
                      'Promoted ${target.email} to $_targetRole.',
                    );
                    widget.onPromoted();
                  } catch (e) {
                    if (!mounted) return;
                    setState(() {
                      _submitting = false;
                      _loadError = e.toString();
                    });
                  }
                },
          child: Text(_submitting ? 'Promoting...' : 'Promote to Admin'),
        ),
      ],
    );
  }
}
