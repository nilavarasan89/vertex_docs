import React, { useEffect, useState } from "react";
import { Search, Shield, UserCheck, UserX } from "lucide-react";
import { apiRequest } from "../api/client";
import { useAuth } from "../context/AuthContext";
import {
  ConfirmModal,
  EmptyState,
  ErrorBanner,
  LoadingSkeleton,
  StatusBadge,
  SuccessBanner,
  formatBytes,
} from "../components/UiPrimitives";

export const UsersPage: React.FC = () => {
  const { hasPermission } = useAuth();
  const canManageUsers = hasPermission("USERS_MANAGE");
  const canManageRoles = hasPermission("ROLES_MANAGE");

  const [items, setItems] = useState<any[]>([]);
  const [presence, setPresence] = useState<any>(null);
  const [pagination, setPagination] = useState({ page: 1, totalPages: 1, total: 0 });
  const [search, setSearch] = useState("");
  const [roleFilter, setRoleFilter] = useState("ALL");
  const [statusFilter, setStatusFilter] = useState("ALL");
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState<string | null>(null);
  const [feedback, setFeedback] = useState<string | null>(null);
  const [selectedUser, setSelectedUser] = useState<any>(null);

  const [confirmState, setConfirmState] = useState<{
    open: boolean;
    type: "STATUS" | "ROLE";
    user: any;
    nextActive?: boolean;
    nextRole?: string;
  }>({ open: false, type: "STATUS", user: null });
  const [actionLoading, setActionLoading] = useState(false);

  const load = async (page = 1) => {
    setLoading(true);
    setError(null);
    try {
      const q = new URLSearchParams({
        page: String(page),
        limit: "15",
        role: roleFilter,
        status: statusFilter,
      });
      if (search.trim()) q.set("search", search.trim());
      const res = await apiRequest(`/admin/users?${q.toString()}`);
      setItems(res.data.items || []);
      setPagination(res.data.pagination || { page: 1, totalPages: 1, total: 0 });
      try {
        const presenceRes = await apiRequest("/admin/presence");
        setPresence(presenceRes.data);
      } catch {
        // Presence fetch is best-effort
      }
    } catch (err: any) {
      setError(err?.message || "Failed to load users");
    } finally {
      setLoading(false);
    }
  };

  useEffect(() => {
    void load(1);
  }, [roleFilter, statusFilter]);

  const openUserDetail = async (id: string) => {
    try {
      const res = await apiRequest(`/admin/users/${id}`);
      setSelectedUser(res.data);
    } catch (err: any) {
      setError(err?.message || "Failed to load user details");
    }
  };

  const handleDeletionAction = async (
    userId: string,
    action: "APPROVE_DEACTIVATE" | "CLEAR_REQUEST"
  ) => {
    setActionLoading(true);
    setError(null);
    setFeedback(null);
    try {
      await apiRequest(`/admin/users/${userId}/deletion-request`, {
        method: "POST",
        body: JSON.stringify({ action }),
      });
      setFeedback(
        action === "APPROVE_DEACTIVATE"
          ? "Deletion request approved and account deactivated."
          : "Deletion request cleared."
      );
      await openUserDetail(userId);
      await load(pagination.page);
    } catch (err: any) {
      setError(err?.message || "Failed to process deletion request");
    } finally {
      setActionLoading(false);
    }
  };

  const executeConfirmedAction = async () => {
    if (!confirmState.user) return;
    setActionLoading(true);
    setFeedback(null);
    try {
      if (confirmState.type === "STATUS") {
        await apiRequest(`/admin/users/${confirmState.user.id}/status`, {
          method: "PATCH",
          body: JSON.stringify({
            isActive: confirmState.nextActive,
            reason: confirmState.nextActive ? undefined : "Suspended via Web Admin Control Center",
          }),
        });
        setFeedback(
          `${confirmState.user.email} ${confirmState.nextActive ? "reactivated" : "suspended"}.`
        );
      } else if (confirmState.type === "ROLE" && confirmState.nextRole) {
        await apiRequest(`/admin/users/${confirmState.user.id}/role`, {
          method: "PATCH",
          body: JSON.stringify({ role: confirmState.nextRole }),
        });
        setFeedback(`Updated role for ${confirmState.user.email} to ${confirmState.nextRole}.`);
      }
      setConfirmState({ open: false, type: "STATUS", user: null });
      await load(pagination.page);
    } catch (err: any) {
      setError(err?.message || "Action failed");
      setConfirmState({ open: false, type: "STATUS", user: null });
    } finally {
      setActionLoading(false);
    }
  };

  return (
    <div className="space-y-4">
      {feedback && <SuccessBanner message={feedback} />}
      {error && <ErrorBanner message={error} onRetry={() => void load(pagination.page)} />}

      <div className="flex flex-wrap gap-3 items-center justify-between">
        <form
          onSubmit={(e) => {
            e.preventDefault();
            void load(1);
          }}
          className="flex items-center gap-2 flex-1 min-w-[240px]"
        >
          <div className="relative flex-1 max-w-md">
            <Search className="w-4 h-4 absolute left-3 top-2.5" style={{ color: "var(--text-secondary)" }} />
            <input
              value={search}
              onChange={(e) => setSearch(e.target.value)}
              placeholder="Search by name, email, or user ID..."
              className="w-full pl-9 pr-3 py-2 rounded-xl border text-sm"
              style={{
                backgroundColor: "var(--bg-card)",
                borderColor: "var(--border-color)",
                color: "var(--text-main)",
              }}
            />
          </div>
          <button
            type="submit"
            className="px-4 py-2 rounded-xl text-sm font-semibold"
            style={{ backgroundColor: "var(--primary)", color: "#00130E" }}
          >
            Search
          </button>
        </form>

        <div className="flex gap-2">
          <select
            value={roleFilter}
            onChange={(e) => setRoleFilter(e.target.value)}
            className="px-3 py-2 rounded-xl border text-sm"
            style={{
              backgroundColor: "var(--bg-card)",
              borderColor: "var(--border-color)",
              color: "var(--text-main)",
            }}
          >
            <option value="ALL">All Roles</option>
            <option value="USER">USER</option>
            <option value="SUPER_ADMIN">SUPER_ADMIN</option>
            <option value="OPERATIONS_ADMIN">OPERATIONS_ADMIN</option>
            <option value="FINANCE_ADMIN">FINANCE_ADMIN</option>
            <option value="SUPPORT_ADMIN">SUPPORT_ADMIN</option>
          </select>

          <select
            value={statusFilter}
            onChange={(e) => setStatusFilter(e.target.value)}
            className="px-3 py-2 rounded-xl border text-sm"
            style={{
              backgroundColor: "var(--bg-card)",
              borderColor: "var(--border-color)",
              color: "var(--text-main)",
            }}
          >
            <option value="ALL">All Status</option>
            <option value="ACTIVE">Active</option>
            <option value="SUSPENDED">Suspended</option>
            <option value="DELETION_REQUESTED">Deletion Requested</option>
          </select>
        </div>
      </div>

      {loading ? (
        <LoadingSkeleton rows={6} />
      ) : items.length === 0 ? (
        <EmptyState title="No users match your filters" />
      ) : (
        <div className="space-y-3">
          {presence && (
            <div
              className="rounded-xl p-3 border flex flex-wrap items-center gap-3 text-xs"
              style={{ backgroundColor: "var(--bg-card)", borderColor: "var(--border-color)" }}
            >
              <StatusBadge status={`ONLINE: ${presence.onlineCount ?? 0}`} />
              <StatusBadge status={`OFFLINE: ${presence.offlineCount ?? 0}`} />
              <StatusBadge status={`ACTIVE SESSIONS: ${presence.activeSessionsCount ?? 0}`} />
            </div>
          )}
          <div
            className="rounded-xl border overflow-x-auto"
            style={{ backgroundColor: "var(--bg-card)", borderColor: "var(--border-color)" }}
          >
          <table className="w-full text-sm text-left">
            <thead>
              <tr className="border-b text-xs uppercase" style={{ borderColor: "var(--border-color)", color: "var(--text-secondary)" }}>
                <th className="p-3">User</th>
                <th className="p-3">Role</th>
                <th className="p-3">Plan</th>
                <th className="p-3">Storage</th>
                <th className="p-3">Status</th>
                <th className="p-3">Actions</th>
              </tr>
            </thead>
            <tbody>
              {items.map((u) => (
                <tr key={u.id} className="border-b" style={{ borderColor: "var(--border-color)" }}>
                  <td className="p-3">
                    <button
                      onClick={() => void openUserDetail(u.id)}
                      className="text-left hover:underline"
                    >
                      <div className="font-semibold">{u.fullName || "Unnamed User"}</div>
                      <div className="text-xs" style={{ color: "var(--text-secondary)" }}>
                        {u.email}
                      </div>
                    </button>
                  </td>
                  <td className="p-3 font-mono text-xs">{u.role}</td>
                  <td className="p-3 text-xs">{u.subscriptionStatus} ({u.storagePlan})</td>
                  <td className="p-3 text-xs">{formatBytes(u.storageUsedBytes)}</td>
                  <td className="p-3">
                    <div className="flex flex-wrap gap-1.5">
                      <StatusBadge status={u.isActive ? "ACTIVE" : "SUSPENDED"} />
                      {presence && (
                        <StatusBadge
                          status={
                            (presence.onlineUsers || []).some((ou: any) => ou.id === u.id)
                              ? "ONLINE"
                              : "OFFLINE"
                          }
                        />
                      )}
                    </div>
                  </td>
                  <td className="p-3">
                    <div className="flex items-center gap-2">
                      {canManageUsers && (
                        <button
                          onClick={() =>
                            setConfirmState({
                              open: true,
                              type: "STATUS",
                              user: u,
                              nextActive: !u.isActive,
                            })
                          }
                          className="p-1.5 rounded-lg border text-xs"
                          style={{ borderColor: "var(--border-color)" }}
                          title={u.isActive ? "Suspend user" : "Reactivate user"}
                        >
                          {u.isActive ? <UserX className="w-4 h-4 text-red-400" /> : <UserCheck className="w-4 h-4 text-emerald-400" />}
                        </button>
                      )}
                      {canManageRoles && (
                        <select
                          aria-label={`Change role for ${u.email}`}
                          value={u.role}
                          onChange={(e) =>
                            setConfirmState({
                              open: true,
                              type: "ROLE",
                              user: u,
                              nextRole: e.target.value,
                            })
                          }
                          className="px-2 py-1 rounded-lg border text-xs"
                          style={{
                            backgroundColor: "var(--bg-secondary)",
                            borderColor: "var(--border-color)",
                            color: "var(--text-main)",
                          }}
                        >
                          <option value="USER">USER</option>
                          <option value="SUPPORT_ADMIN">SUPPORT_ADMIN</option>
                          <option value="FINANCE_ADMIN">FINANCE_ADMIN</option>
                          <option value="OPERATIONS_ADMIN">OPERATIONS_ADMIN</option>
                          <option value="SUPER_ADMIN">SUPER_ADMIN</option>
                        </select>
                      )}
                    </div>
                  </td>
                </tr>
              ))}
            </tbody>
          </table>
          </div>
        </div>
      )}

      <div className="flex items-center justify-between text-xs" style={{ color: "var(--text-secondary)" }}>
        <span>Total: {pagination.total} users</span>
        <div className="flex gap-2">
          <button
            disabled={pagination.page <= 1}
            onClick={() => void load(pagination.page - 1)}
            className="px-3 py-1.5 rounded-lg border disabled:opacity-40"
            style={{ borderColor: "var(--border-color)" }}
          >
            Previous
          </button>
          <span className="px-2 py-1.5">
            Page {pagination.page} / {pagination.totalPages}
          </span>
          <button
            disabled={pagination.page >= pagination.totalPages}
            onClick={() => void load(pagination.page + 1)}
            className="px-3 py-1.5 rounded-lg border disabled:opacity-40"
            style={{ borderColor: "var(--border-color)" }}
          >
            Next
          </button>
        </div>
      </div>

      {selectedUser && (
        <div
          className="rounded-xl border p-4 space-y-3"
          style={{ backgroundColor: "var(--bg-secondary)", borderColor: "var(--border-color)" }}
        >
          <div className="flex flex-wrap justify-between items-center gap-2">
            <h4 className="font-bold flex items-center gap-2">
              <Shield className="w-4 h-4" style={{ color: "var(--primary)" }} />
              {selectedUser.user.fullName || selectedUser.user.email} ({selectedUser.user.email})
            </h4>
            <button onClick={() => setSelectedUser(null)} className="text-xs underline">
              Close
            </button>
          </div>
          <div className="grid grid-cols-2 sm:grid-cols-4 gap-3 text-xs">
            <div className="rounded-lg border p-2.5" style={{ borderColor: "var(--border-color)" }}>
              <div style={{ color: "var(--text-secondary)" }}>Role & Provider</div>
              <div className="font-semibold mt-0.5">{selectedUser.user.role} • {selectedUser.user.authProvider}</div>
            </div>
            <div className="rounded-lg border p-2.5" style={{ borderColor: "var(--border-color)" }}>
              <div style={{ color: "var(--text-secondary)" }}>Documents & AI</div>
              <div className="font-semibold mt-0.5">
                {selectedUser.user._count?.documents ?? 0} docs • {selectedUser.user._count?.aiConversations ?? 0} chats
              </div>
            </div>
            <div className="rounded-lg border p-2.5" style={{ borderColor: "var(--border-color)" }}>
              <div style={{ color: "var(--text-secondary)" }}>Storage Used / Quota</div>
              <div className="font-semibold mt-0.5">
                {formatBytes(selectedUser.user.storageUsedBytes)} / {formatBytes(selectedUser.user.storageQuotaBytes)}
              </div>
            </div>
            <div className="rounded-lg border p-2.5" style={{ borderColor: "var(--border-color)" }}>
              <div style={{ color: "var(--text-secondary)" }}>Last Login</div>
              <div className="font-semibold mt-0.5">
                {selectedUser.user.lastLoginAt
                  ? new Date(selectedUser.user.lastLoginAt).toLocaleString()
                  : "Never"}
              </div>
            </div>
          </div>
          <p className="text-xs" style={{ color: "var(--text-secondary)" }}>
            ID: {selectedUser.user.id} • Plan: {selectedUser.user.subscriptionStatus} ({selectedUser.user.storagePlan}) • Cloud AI Consent:{" "}
            {selectedUser.user.cloudAiConsent ? "Granted" : "Not granted"} • Registered:{" "}
            {new Date(selectedUser.user.createdAt).toLocaleString()}
          </p>
          {selectedUser.user.deletionRequestedAt && canManageUsers && (
            <div className="rounded-lg border border-amber-500/40 bg-amber-500/10 p-3 flex flex-wrap items-center justify-between gap-2 text-xs">
              <span>
                Deletion requested at {new Date(selectedUser.user.deletionRequestedAt).toLocaleString()}
              </span>
              <div className="flex gap-2">
                <button
                  type="button"
                  disabled={actionLoading}
                  onClick={() => void handleDeletionAction(selectedUser.user.id, "CLEAR_REQUEST")}
                  className="px-2.5 py-1 rounded-lg border"
                  style={{ borderColor: "var(--border-color)" }}
                >
                  Clear Request
                </button>
                <button
                  type="button"
                  disabled={actionLoading}
                  onClick={() => void handleDeletionAction(selectedUser.user.id, "APPROVE_DEACTIVATE")}
                  className="px-2.5 py-1 rounded-lg bg-red-600 text-white font-semibold"
                >
                  Approve & Deactivate
                </button>
              </div>
            </div>
          )}
          {Array.isArray(selectedUser.operationStats) && selectedUser.operationStats.length > 0 && (
            <div className="text-xs">
              <div className="font-semibold mb-1">Recent Document Operations</div>
              <div className="flex flex-wrap gap-1.5">
                {selectedUser.operationStats.map((op: any, idx: number) => (
                  <span
                    key={`${op.operationType}-${op.status}-${idx}`}
                    className="px-2 py-0.5 rounded border font-mono"
                    style={{ borderColor: "var(--border-color)" }}
                  >
                    {op.operationType} ({op.status}): {op.count}
                  </span>
                ))}
              </div>
            </div>
          )}
        </div>
      )}

      <ConfirmModal
        open={confirmState.open}
        title={confirmState.type === "ROLE" ? "Confirm Role Change" : "Confirm Account Status Change"}
        description={
          confirmState.type === "ROLE"
            ? `Change role for ${confirmState.user?.email} to ${confirmState.nextRole}? This action is audited.`
            : `${confirmState.nextActive ? "Reactivate" : "Suspend"} ${confirmState.user?.email}?`
        }
        danger={confirmState.type === "STATUS" && !confirmState.nextActive}
        loading={actionLoading}
        onConfirm={() => void executeConfirmedAction()}
        onCancel={() => setConfirmState({ open: false, type: "STATUS", user: null })}
      />
    </div>
  );
};
