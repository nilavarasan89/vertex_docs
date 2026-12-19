import React, { useEffect, useState } from "react";
import { apiRequest } from "../api/client";
import { useAuth } from "../context/AuthContext";
import {
  ConfirmModal,
  EmptyState,
  ErrorBanner,
  KpiCard,
  LoadingSkeleton,
  StatusBadge,
  SuccessBanner,
  formatInrFromPaise,
} from "../components/UiPrimitives";

export const SubscriptionsPage: React.FC = () => {
  const { hasPermission } = useAuth();
  const canManageSubs = hasPermission("SUBSCRIPTIONS_MANAGE");
  const [data, setData] = useState<any>(null);
  const [page, setPage] = useState(1);
  const [statusFilter, setStatusFilter] = useState("ALL");
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState<string | null>(null);
  const [feedback, setFeedback] = useState<string | null>(null);
  const [manageTarget, setManageTarget] = useState<any>(null);
  const [nextPlan, setNextPlan] = useState<"FREE" | "SUBSCRIPTION">("SUBSCRIPTION");
  const [nextSubStatus, setNextSubStatus] = useState<"FREE" | "ACTIVE" | "CANCELLED" | "EXPIRED">("ACTIVE");
  const [manageReason, setManageReason] = useState("");
  const [saving, setSaving] = useState(false);

  const load = async (targetPage = page) => {
    setLoading(true);
    setError(null);
    try {
      const q = new URLSearchParams({
        page: String(targetPage),
        limit: "15",
        status: statusFilter,
      });
      const res = await apiRequest(`/admin/subscriptions?${q.toString()}`);
      setData(res.data);
      setPage(res.data?.pagination?.page || targetPage);
    } catch (err: any) {
      setError(err?.message || "Failed to load subscriptions");
    } finally {
      setLoading(false);
    }
  };

  useEffect(() => {
    void load(1);
  }, [statusFilter]);

  const handleManageSubscription = async () => {
    if (!manageTarget || manageReason.trim().length < 3) return;
    setSaving(true);
    setError(null);
    setFeedback(null);
    try {
      await apiRequest(`/admin/subscriptions/users/${manageTarget.id}`, {
        method: "PATCH",
        body: JSON.stringify({
          storagePlan: nextPlan,
          subscriptionStatus: nextSubStatus,
          durationDays: 30,
          reason: manageReason.trim(),
        }),
      });
      setFeedback(`Updated subscription for ${manageTarget.email}.`);
      setManageTarget(null);
      setManageReason("");
      await load(page);
    } catch (err: any) {
      setError(err?.message || "Failed to update subscription");
      setManageTarget(null);
    } finally {
      setSaving(false);
    }
  };

  if (loading && !data) return <LoadingSkeleton rows={5} />;
  if (error && !data) return <ErrorBanner message={error} onRetry={() => void load(1)} />;
  if (!data) return <EmptyState title="Data unavailable" />;

  const s = data.summary || {};
  const pagination = data.pagination || { page: 1, totalPages: 1, total: 0 };
  return (
    <div className="space-y-6">
      {feedback && <SuccessBanner message={feedback} />}
      {error && <ErrorBanner message={error} onRetry={() => void load(page)} />}

      <div className="flex flex-wrap items-center justify-between gap-2">
        <select
          value={statusFilter}
          onChange={(e) => setStatusFilter(e.target.value)}
          className="px-3 py-1.5 rounded-xl border text-sm"
          style={{ backgroundColor: "var(--bg-card)", borderColor: "var(--border-color)", color: "var(--text-main)" }}
        >
          <option value="ALL">All Transactions</option>
          <option value="ACTIVE">ACTIVE / CAPTURED</option>
          <option value="PENDING">PENDING</option>
          <option value="FAILED">FAILED</option>
        </select>
        <button
          onClick={() => void load(page)}
          className="px-3 py-1.5 rounded-lg border text-xs font-semibold"
          style={{ backgroundColor: "var(--bg-card)", borderColor: "var(--border-color)" }}
        >
          Refresh
        </button>
      </div>

      <div className="grid grid-cols-2 lg:grid-cols-4 gap-4">
        <KpiCard label="Active Pro" value={s.activeCount ?? 0} />
        <KpiCard label="Free Users" value={s.freeCount ?? 0} />
        <KpiCard label="Expired" value={s.expiredCount ?? 0} />
        <KpiCard label="Cancelled" value={s.cancelledCount ?? 0} />
      </div>

      <div
        className="rounded-xl border p-4"
        style={{ backgroundColor: "var(--bg-card)", borderColor: "var(--border-color)" }}
      >
        <h3 className="text-sm font-semibold mb-3">Configured Plans</h3>
        {(!data.plans || data.plans.length === 0) ? (
          <EmptyState title="No subscription plans in database" />
        ) : (
          <div className="grid grid-cols-1 md:grid-cols-3 gap-4">
            {data.plans.map((p: any) => (
              <div
                key={p.id}
                className="rounded-xl border p-4"
                style={{ backgroundColor: "var(--bg-secondary)", borderColor: "var(--border-color)" }}
              >
                <div className="flex justify-between items-center">
                  <span className="font-bold">{p.name}</span>
                  <StatusBadge status={p.isActive ? "ACTIVE" : "INACTIVE"} />
                </div>
                <div className="text-xl font-bold mt-2">{formatInrFromPaise(p.pricePaise)}</div>
                <div className="text-xs mt-1" style={{ color: "var(--text-secondary)" }}>
                  Cycle: {p.billingCycle} • {p.durationDays} days
                </div>
              </div>
            ))}
          </div>
        )}
      </div>

      <div
        className="rounded-xl border p-4 overflow-x-auto"
        style={{ backgroundColor: "var(--bg-card)", borderColor: "var(--border-color)" }}
      >
        <h3 className="text-sm font-semibold mb-3">Subscribed Users</h3>
        {(!data.subscribedUsers || data.subscribedUsers.length === 0) ? (
          <EmptyState title="No subscribed users found" />
        ) : (
          <table className="w-full text-sm text-left">
            <thead>
              <tr className="border-b text-xs uppercase" style={{ borderColor: "var(--border-color)", color: "var(--text-secondary)" }}>
                <th className="p-2">User</th>
                <th className="p-2">Plan</th>
                <th className="p-2">Status</th>
                <th className="p-2">Expires</th>
                {canManageSubs && <th className="p-2">Action</th>}
              </tr>
            </thead>
            <tbody>
              {data.subscribedUsers.map((u: any) => (
                <tr key={u.id} className="border-b" style={{ borderColor: "var(--border-color)" }}>
                  <td className="p-2">{u.email}</td>
                  <td className="p-2 font-mono text-xs">{u.storagePlan}</td>
                  <td className="p-2"><StatusBadge status={u.subscriptionStatus} /></td>
                  <td className="p-2 text-xs" style={{ color: "var(--text-secondary)" }}>
                    {u.subscriptionExpiresAt ? new Date(u.subscriptionExpiresAt).toLocaleDateString() : "-"}
                  </td>
                  {canManageSubs && (
                    <td className="p-2">
                      <button
                        onClick={() => {
                          setManageTarget(u);
                          setNextPlan(u.storagePlan === "FREE" ? "FREE" : "SUBSCRIPTION");
                          setNextSubStatus((u.subscriptionStatus || "ACTIVE") as any);
                        }}
                        className="px-2.5 py-1 rounded-lg border text-xs font-medium"
                        style={{ borderColor: "var(--border-color)" }}
                      >
                        Manage
                      </button>
                    </td>
                  )}
                </tr>
              ))}
            </tbody>
          </table>
        )}
      </div>

      <div
        className="rounded-xl border p-4 overflow-x-auto"
        style={{ backgroundColor: "var(--bg-card)", borderColor: "var(--border-color)" }}
      >
        <h3 className="text-sm font-semibold mb-3">Subscription Transactions</h3>
        {(!data.transactions || data.transactions.length === 0) ? (
          <EmptyState title="No subscription transactions recorded" />
        ) : (
          <table className="w-full text-sm text-left">
            <thead>
              <tr className="border-b text-xs uppercase" style={{ borderColor: "var(--border-color)", color: "var(--text-secondary)" }}>
                <th className="p-2">User</th>
                <th className="p-2">Plan</th>
                <th className="p-2">Amount</th>
                <th className="p-2">Status</th>
                <th className="p-2">Date</th>
              </tr>
            </thead>
            <tbody>
              {data.transactions.map((t: any) => (
                <tr key={t.id} className="border-b" style={{ borderColor: "var(--border-color)" }}>
                  <td className="p-2">{t.user?.email || "Anonymized"}</td>
                  <td className="p-2">{t.planName} ({t.billingCycle})</td>
                  <td className="p-2">{formatInrFromPaise(t.amount)}</td>
                  <td className="p-2"><StatusBadge status={t.status} /></td>
                  <td className="p-2 text-xs" style={{ color: "var(--text-secondary)" }}>
                    {new Date(t.createdAt).toLocaleString()}
                  </td>
                </tr>
              ))}
            </tbody>
          </table>
        )}
        <div className="flex items-center justify-between text-xs mt-3" style={{ color: "var(--text-secondary)" }}>
          <span>Total: {pagination.total} transactions</span>
          <div className="flex gap-2">
            <button
              disabled={pagination.page <= 1}
              onClick={() => void load(pagination.page - 1)}
              className="px-3 py-1 rounded-lg border disabled:opacity-40"
              style={{ borderColor: "var(--border-color)" }}
            >
              Previous
            </button>
            <span className="px-2 py-1">Page {pagination.page} / {pagination.totalPages}</span>
            <button
              disabled={pagination.page >= pagination.totalPages}
              onClick={() => void load(pagination.page + 1)}
              className="px-3 py-1 rounded-lg border disabled:opacity-40"
              style={{ borderColor: "var(--border-color)" }}
            >
              Next
            </button>
          </div>
        </div>
      </div>

      <ConfirmModal
        open={Boolean(manageTarget)}
        title="Manage User Subscription"
        description={`Update subscription entitlements for ${manageTarget?.email}.`}
        confirmLabel="Save Subscription"
        loading={saving}
        onConfirm={() => void handleManageSubscription()}
        onCancel={() => setManageTarget(null)}
      >
        <div className="space-y-3">
          <select
            value={nextPlan}
            onChange={(e) => setNextPlan(e.target.value as any)}
            className="w-full px-3 py-2 rounded-xl border text-sm"
            style={{ backgroundColor: "var(--bg-card)", borderColor: "var(--border-color)", color: "var(--text-main)" }}
          >
            <option value="SUBSCRIPTION">SUBSCRIPTION (Pro)</option>
            <option value="FREE">FREE</option>
          </select>
          <select
            value={nextSubStatus}
            onChange={(e) => setNextSubStatus(e.target.value as any)}
            className="w-full px-3 py-2 rounded-xl border text-sm"
            style={{ backgroundColor: "var(--bg-card)", borderColor: "var(--border-color)", color: "var(--text-main)" }}
          >
            <option value="ACTIVE">ACTIVE</option>
            <option value="FREE">FREE</option>
            <option value="CANCELLED">CANCELLED</option>
            <option value="EXPIRED">EXPIRED</option>
          </select>
          <input
            value={manageReason}
            onChange={(e) => setManageReason(e.target.value)}
            placeholder="Audit reason (min 3 chars)"
            className="w-full px-3 py-2 rounded-xl border text-sm"
            style={{ backgroundColor: "var(--bg-card)", borderColor: "var(--border-color)", color: "var(--text-main)" }}
          />
        </div>
      </ConfirmModal>
    </div>
  );
};

export const PaymentsPage: React.FC = () => {
  const { hasPermission } = useAuth();
  const canRefund = hasPermission("PAYMENTS_REFUND");

  const [data, setData] = useState<any>(null);
  const [page, setPage] = useState(1);
  const [search, setSearch] = useState("");
  const [statusFilter, setStatusFilter] = useState("ALL");
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState<string | null>(null);
  const [feedback, setFeedback] = useState<string | null>(null);
  const [refundTarget, setRefundTarget] = useState<any>(null);
  const [refundReason, setRefundReason] = useState("");
  const [refundAmountInr, setRefundAmountInr] = useState("");
  const [refunding, setRefunding] = useState(false);

  const load = async (targetPage = page) => {
    setLoading(true);
    setError(null);
    try {
      const q = new URLSearchParams({
        page: String(targetPage),
        limit: "15",
        status: statusFilter,
      });
      if (search.trim()) q.set("search", search.trim());
      const res = await apiRequest(`/admin/payments?${q.toString()}`);
      setData(res.data);
      setPage(res.data?.pagination?.page || targetPage);
    } catch (err: any) {
      setError(err?.message || "Failed to load payments");
    } finally {
      setLoading(false);
    }
  };

  useEffect(() => {
    void load(1);
  }, [statusFilter]);

  const handleRefund = async () => {
    if (!refundTarget || refundReason.trim().length < 3) return;
    setRefunding(true);
    setError(null);
    try {
      const parsedInr = Number.parseFloat(refundAmountInr);
      const amountPaise =
        Number.isFinite(parsedInr) && parsedInr > 0 ? Math.round(parsedInr * 100) : undefined;
      await apiRequest(`/admin/payments/${refundTarget.id}/refund`, {
        method: "POST",
        body: JSON.stringify({
          reason: refundReason.trim(),
          ...(amountPaise ? { amountPaise } : {}),
        }),
      });
      setFeedback(`Refund processed for order ${refundTarget.orderId}`);
      setRefundTarget(null);
      setRefundReason("");
      setRefundAmountInr("");
      await load(page);
    } catch (err: any) {
      setError(err?.message || "Refund failed");
      setRefundTarget(null);
    } finally {
      setRefunding(false);
    }
  };

  if (loading) return <LoadingSkeleton rows={5} />;
  if (error && !data) return <ErrorBanner message={error} onRetry={() => void load()} />;
  const s = data?.summary || {};

  return (
    <div className="space-y-6">
      {feedback && <SuccessBanner message={feedback} />}
      {error && <ErrorBanner message={error} />}

      <div className="grid grid-cols-2 lg:grid-cols-4 gap-4">
        <KpiCard label="Verified Revenue" value={formatInrFromPaise(s.totalCapturedPaise)} />
        <KpiCard label="Captured Payments" value={s.capturedCount ?? 0} />
        <KpiCard label="Failed Payments" value={s.failedCount ?? 0} />
        <KpiCard label="Refunded / Disputes" value={`${s.refundedCount ?? 0} / ${s.disputeCount ?? 0}`} />
      </div>

      <div className="flex flex-wrap justify-between items-center gap-3">
        <span className="text-xs" style={{ color: "var(--text-secondary)" }}>
          Razorpay Gateway: {data?.razorpayConfigured ? "Configured" : "Not configured"}
        </span>
        <div className="flex flex-wrap gap-2 items-center">
          <form
            onSubmit={(e) => {
              e.preventDefault();
              void load(1);
            }}
            className="flex gap-2"
          >
            <input
              value={search}
              onChange={(e) => setSearch(e.target.value)}
              placeholder="Order ID, payment ID, or email..."
              className="px-3 py-1.5 rounded-xl border text-sm"
              style={{ backgroundColor: "var(--bg-card)", borderColor: "var(--border-color)", color: "var(--text-main)" }}
            />
            <button
              type="submit"
              className="px-3 py-1.5 rounded-xl text-xs font-semibold"
              style={{ backgroundColor: "var(--primary)", color: "#00130E" }}
            >
              Search
            </button>
          </form>
          <select
            value={statusFilter}
            onChange={(e) => setStatusFilter(e.target.value)}
            className="px-3 py-1.5 rounded-xl border text-sm"
            style={{
              backgroundColor: "var(--bg-card)",
              borderColor: "var(--border-color)",
              color: "var(--text-main)",
            }}
          >
            <option value="ALL">All Status</option>
            <option value="CAPTURED">CAPTURED</option>
            <option value="PENDING">PENDING</option>
            <option value="FAILED">FAILED</option>
            <option value="REFUNDED">REFUNDED</option>
          </select>
          <button
            onClick={() => void load(page)}
            className="px-3 py-1.5 rounded-lg border text-xs font-semibold"
            style={{ backgroundColor: "var(--bg-card)", borderColor: "var(--border-color)" }}
          >
            Refresh
          </button>
        </div>
      </div>

      {(!data?.items || data.items.length === 0) ? (
        <EmptyState title="No Razorpay transactions found" />
      ) : (
        <div
          className="rounded-xl border overflow-x-auto"
          style={{ backgroundColor: "var(--bg-card)", borderColor: "var(--border-color)" }}
        >
          <table className="w-full text-sm text-left">
            <thead>
              <tr className="border-b text-xs uppercase" style={{ borderColor: "var(--border-color)", color: "var(--text-secondary)" }}>
                <th className="p-3">Order / Payment ID</th>
                <th className="p-3">User</th>
                <th className="p-3">Amount</th>
                <th className="p-3">Status</th>
                <th className="p-3">Date</th>
                {canRefund && <th className="p-3">Action</th>}
              </tr>
            </thead>
            <tbody>
              {data.items.map((p: any) => (
                <tr key={p.id} className="border-b" style={{ borderColor: "var(--border-color)" }}>
                  <td className="p-3 font-mono text-xs">
                    <div>{p.orderId}</div>
                    <div style={{ color: "var(--text-secondary)" }}>{p.paymentId || "-"}</div>
                  </td>
                  <td className="p-3">{p.user?.email || "Anonymized"}</td>
                  <td className="p-3 font-semibold">{formatInrFromPaise(p.amount)}</td>
                  <td className="p-3"><StatusBadge status={p.status} /></td>
                  <td className="p-3 text-xs" style={{ color: "var(--text-secondary)" }}>
                    {new Date(p.createdAt).toLocaleString()}
                  </td>
                  {canRefund && (
                    <td className="p-3">
                      {p.status === "CAPTURED" && p.paymentId ? (
                        <button
                          onClick={() => setRefundTarget(p)}
                          className="px-2.5 py-1 rounded-lg text-xs font-semibold border border-red-500/40 text-red-400 hover:bg-red-500/10"
                        >
                          Refund
                        </button>
                      ) : (
                        <span className="text-xs" style={{ color: "var(--text-secondary)" }}>-</span>
                      )}
                    </td>
                  )}
                </tr>
              ))}
            </tbody>
          </table>
          <div className="flex items-center justify-between text-xs p-3" style={{ color: "var(--text-secondary)" }}>
            <span>Total: {data?.pagination?.total ?? data.items.length} payments</span>
            <div className="flex gap-2">
              <button
                disabled={(data?.pagination?.page ?? 1) <= 1}
                onClick={() => void load((data?.pagination?.page ?? 1) - 1)}
                className="px-3 py-1 rounded-lg border disabled:opacity-40"
                style={{ borderColor: "var(--border-color)" }}
              >
                Previous
              </button>
              <span className="px-2 py-1">
                Page {data?.pagination?.page ?? 1} / {data?.pagination?.totalPages ?? 1}
              </span>
              <button
                disabled={(data?.pagination?.page ?? 1) >= (data?.pagination?.totalPages ?? 1)}
                onClick={() => void load((data?.pagination?.page ?? 1) + 1)}
                className="px-3 py-1 rounded-lg border disabled:opacity-40"
                style={{ borderColor: "var(--border-color)" }}
              >
                Next
              </button>
            </div>
          </div>
        </div>
      )}

      <ConfirmModal
        open={Boolean(refundTarget)}
        title="Confirm Razorpay Refund"
        description={`Issue refund (max ${formatInrFromPaise(refundTarget?.amount)}) for order ${refundTarget?.orderId}?`}
        confirmLabel="Issue Refund"
        danger
        loading={refunding}
        onConfirm={() => void handleRefund()}
        onCancel={() => {
          setRefundTarget(null);
          setRefundAmountInr("");
        }}
      >
        <div className="space-y-3">
          <input
            type="number"
            min="1"
            step="0.01"
            value={refundAmountInr}
            onChange={(e) => setRefundAmountInr(e.target.value)}
            placeholder="Partial refund amount in INR (leave blank for full)"
            className="w-full px-3 py-2 rounded-xl border text-sm"
            style={{
              backgroundColor: "var(--bg-card)",
              borderColor: "var(--border-color)",
              color: "var(--text-main)",
            }}
          />
          <input
            value={refundReason}
            onChange={(e) => setRefundReason(e.target.value)}
            placeholder="Enter refund reason (required, min 3 chars)"
            className="w-full px-3 py-2 rounded-xl border text-sm"
            style={{
              backgroundColor: "var(--bg-card)",
              borderColor: "var(--border-color)",
              color: "var(--text-main)",
            }}
          />
        </div>
      </ConfirmModal>
    </div>
  );
};
