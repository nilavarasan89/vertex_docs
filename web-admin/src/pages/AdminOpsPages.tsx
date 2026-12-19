import React, { useEffect, useState } from "react";
import { apiRequest } from "../api/client";
import { useAuth } from "../context/AuthContext";
import { useTheme } from "../context/ThemeContext";
import {
  ConfirmModal,
  EmptyState,
  ErrorBanner,
  LoadingSkeleton,
  StatusBadge,
  SuccessBanner,
} from "../components/UiPrimitives";

export const NotificationsPage: React.FC = () => {
  const { hasPermission } = useAuth();
  const canManage = hasPermission("NOTIFICATIONS_MANAGE");
  const [items, setItems] = useState<any[]>([]);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState<string | null>(null);
  const [feedback, setFeedback] = useState<string | null>(null);
  const [statusFilter, setStatusFilter] = useState("");

  const [title, setTitle] = useState("");
  const [message, setMessage] = useState("");
  const [category, setCategory] = useState("GENERAL");
  const [severity, setSeverity] = useState("INFO");
  const [scheduledAt, setScheduledAt] = useState("");
  const [expiresAt, setExpiresAt] = useState("");
  const [publishConfirm, setPublishConfirm] = useState<string | null>(null);
  const [deleteConfirm, setDeleteConfirm] = useState<string | null>(null);

  const [editItem, setEditItem] = useState<any | null>(null);
  const [editTitle, setEditTitle] = useState("");
  const [editMessage, setEditMessage] = useState("");
  const [editCategory, setEditCategory] = useState("GENERAL");
  const [editSeverity, setEditSeverity] = useState("INFO");
  const [editStatus, setEditStatus] = useState("DRAFT");

  const load = async (status = statusFilter) => {
    setLoading(true);
    setError(null);
    try {
      const qs = status ? `?status=${encodeURIComponent(status)}` : "";
      const res = await apiRequest(`/admin/notifications${qs}`);
      setItems(res.data?.items || []);
    } catch (err: any) {
      setError(err?.message || "Failed to load notifications");
    } finally {
      setLoading(false);
    }
  };

  useEffect(() => {
    void load(statusFilter);
  }, [statusFilter]);

  const createDraft = async (e: React.FormEvent) => {
    e.preventDefault();
    setError(null);
    setFeedback(null);
    if (title.trim().length < 2 || message.trim().length < 2) {
      setError("Title and message must be at least 2 characters.");
      return;
    }
    try {
      await apiRequest("/admin/notifications", {
        method: "POST",
        body: JSON.stringify({
          title: title.trim(),
          message: message.trim(),
          category,
          severity,
          status: scheduledAt ? "SCHEDULED" : "DRAFT",
          ...(scheduledAt ? { scheduledAt: new Date(scheduledAt).toISOString() } : {}),
          ...(expiresAt ? { expiresAt: new Date(expiresAt).toISOString() } : {}),
        }),
      });
      setTitle("");
      setMessage("");
      setScheduledAt("");
      setExpiresAt("");
      setFeedback(scheduledAt ? "Scheduled announcement created." : "Announcement draft created.");
      await load();
    } catch (err: any) {
      setError(err?.message || "Failed to create announcement");
    }
  };

  const publishNow = async () => {
    if (!publishConfirm) return;
    try {
      await apiRequest(`/admin/notifications/${publishConfirm}/publish`, { method: "POST" });
      setFeedback("Announcement published to active users.");
      setPublishConfirm(null);
      await load();
    } catch (err: any) {
      setError(err?.message || "Failed to publish");
      setPublishConfirm(null);
    }
  };

  const openEditModal = (a: any) => {
    setEditItem(a);
    setEditTitle(a.title || "");
    setEditMessage(a.message || "");
    setEditCategory(a.category || "GENERAL");
    setEditSeverity(a.severity || "INFO");
    setEditStatus(a.status || "DRAFT");
  };

  const saveEdit = async (e: React.FormEvent) => {
    e.preventDefault();
    if (!editItem) return;
    setError(null);
    try {
      await apiRequest(`/admin/notifications/${editItem.id}`, {
        method: "PATCH",
        body: JSON.stringify({
          title: editTitle.trim(),
          message: editMessage.trim(),
          category: editCategory,
          severity: editSeverity,
          status: editStatus,
        }),
      });
      setFeedback("Announcement updated.");
      setEditItem(null);
      await load();
    } catch (err: any) {
      setError(err?.message || "Failed to update announcement");
    }
  };

  const deleteAnnouncement = async () => {
    if (!deleteConfirm) return;
    try {
      await apiRequest(`/admin/notifications/${deleteConfirm}`, { method: "DELETE" });
      setFeedback("Announcement deleted.");
      setDeleteConfirm(null);
      await load();
    } catch (err: any) {
      setError(err?.message || "Failed to delete announcement");
      setDeleteConfirm(null);
    }
  };

  return (
    <div className="space-y-6">
      {feedback && <SuccessBanner message={feedback} />}
      {error && <ErrorBanner message={error} onRetry={() => void load()} />}

      <div className="flex flex-wrap items-center justify-between gap-3">
        <div className="flex items-center gap-2">
          <select
            aria-label="Notification Status Filter"
            value={statusFilter}
            onChange={(e) => setStatusFilter(e.target.value)}
            className="px-3 py-1.5 rounded-xl border text-xs"
            style={{ backgroundColor: "var(--bg-card)", borderColor: "var(--border-color)", color: "var(--text-main)" }}
          >
            <option value="">All Statuses</option>
            <option value="DRAFT">DRAFT</option>
            <option value="SCHEDULED">SCHEDULED</option>
            <option value="PUBLISHED">PUBLISHED</option>
            <option value="ARCHIVED">ARCHIVED</option>
          </select>
        </div>
        <button
          type="button"
          onClick={() => void load()}
          className="px-3 py-1.5 rounded-lg text-xs font-semibold border"
          style={{ backgroundColor: "var(--bg-card)", borderColor: "var(--border-color)", color: "var(--text-main)" }}
        >
          Refresh
        </button>
      </div>

      {canManage && (
        <form
          onSubmit={createDraft}
          className="rounded-xl border p-4 space-y-3"
          style={{ backgroundColor: "var(--bg-card)", borderColor: "var(--border-color)" }}
        >
          <h3 className="text-sm font-semibold">Create Announcement</h3>
          <div className="grid grid-cols-1 md:grid-cols-3 gap-3">
            <input
              required
              minLength={2}
              value={title}
              onChange={(e) => setTitle(e.target.value)}
              placeholder="Announcement title"
              className="px-3 py-2 rounded-xl border text-sm"
              style={{ backgroundColor: "var(--bg-secondary)", borderColor: "var(--border-color)", color: "var(--text-main)" }}
            />
            <select
              value={category}
              onChange={(e) => setCategory(e.target.value)}
              className="px-3 py-2 rounded-xl border text-sm"
              style={{ backgroundColor: "var(--bg-secondary)", borderColor: "var(--border-color)", color: "var(--text-main)" }}
            >
              <option value="GENERAL">GENERAL</option>
              <option value="MAINTENANCE">MAINTENANCE</option>
              <option value="FEATURE">FEATURE</option>
              <option value="SECURITY">SECURITY</option>
            </select>
            <select
              value={severity}
              onChange={(e) => setSeverity(e.target.value)}
              className="px-3 py-2 rounded-xl border text-sm"
              style={{ backgroundColor: "var(--bg-secondary)", borderColor: "var(--border-color)", color: "var(--text-main)" }}
            >
              <option value="INFO">INFO</option>
              <option value="WARNING">WARNING</option>
              <option value="CRITICAL">CRITICAL</option>
            </select>
          </div>
          <div className="grid grid-cols-1 md:grid-cols-2 gap-3">
            <label className="text-xs space-y-1">
              <span style={{ color: "var(--text-secondary)" }}>Schedule At (optional)</span>
              <input
                type="datetime-local"
                value={scheduledAt}
                onChange={(e) => setScheduledAt(e.target.value)}
                className="w-full px-3 py-2 rounded-xl border text-sm"
                style={{ backgroundColor: "var(--bg-secondary)", borderColor: "var(--border-color)", color: "var(--text-main)" }}
              />
            </label>
            <label className="text-xs space-y-1">
              <span style={{ color: "var(--text-secondary)" }}>Expires At (optional)</span>
              <input
                type="datetime-local"
                value={expiresAt}
                onChange={(e) => setExpiresAt(e.target.value)}
                className="w-full px-3 py-2 rounded-xl border text-sm"
                style={{ backgroundColor: "var(--bg-secondary)", borderColor: "var(--border-color)", color: "var(--text-main)" }}
              />
            </label>
          </div>
          <textarea
            required
            minLength={2}
            rows={2}
            value={message}
            onChange={(e) => setMessage(e.target.value)}
            placeholder="Announcement message..."
            className="w-full px-3 py-2 rounded-xl border text-sm"
            style={{ backgroundColor: "var(--bg-secondary)", borderColor: "var(--border-color)", color: "var(--text-main)" }}
          />
          <button
            type="submit"
            className="px-4 py-2 rounded-xl text-sm font-semibold"
            style={{ backgroundColor: "var(--primary)", color: "#00130E" }}
          >
            {scheduledAt ? "Schedule Announcement" : "Save Draft"}
          </button>
        </form>
      )}

      {loading ? (
        <LoadingSkeleton rows={4} />
      ) : items.length === 0 ? (
        <EmptyState title="No announcements yet" />
      ) : (
        <div className="space-y-3">
          {items.map((a) => (
            <div
              key={a.id}
              className="rounded-xl border p-4 flex flex-wrap justify-between gap-3"
              style={{ backgroundColor: "var(--bg-card)", borderColor: "var(--border-color)" }}
            >
              <div>
                <div className="flex items-center gap-2 flex-wrap">
                  <span className="font-semibold">{a.title}</span>
                  <StatusBadge status={a.status} />
                  <StatusBadge status={a.severity} />
                  {a.category && (
                    <span className="text-[11px] font-mono px-2 py-0.5 rounded border" style={{ borderColor: "var(--border-color)" }}>
                      {a.category}
                    </span>
                  )}
                </div>
                <p className="text-sm mt-1" style={{ color: "var(--text-secondary)" }}>
                  {a.message}
                </p>
                <p className="text-xs mt-1" style={{ color: "var(--text-secondary)" }}>
                  Deliveries: {a.deliveryCount ?? 0} • Created: {new Date(a.createdAt).toLocaleString()}
                  {a.expiresAt ? ` • Expires: ${new Date(a.expiresAt).toLocaleString()}` : ""}
                </p>
              </div>
              {canManage && (
                <div className="flex flex-wrap gap-2 self-start">
                  <button
                    type="button"
                    onClick={() => openEditModal(a)}
                    className="px-3 py-1.5 rounded-lg text-xs font-medium border"
                    style={{ borderColor: "var(--border-color)" }}
                  >
                    Edit
                  </button>
                  {a.status !== "PUBLISHED" && (
                    <button
                      type="button"
                      onClick={() => setPublishConfirm(a.id)}
                      className="px-3 py-1.5 rounded-lg text-xs font-semibold"
                      style={{ backgroundColor: "var(--primary)", color: "#00130E" }}
                    >
                      Publish Now
                    </button>
                  )}
                  <button
                    type="button"
                    onClick={() => setDeleteConfirm(a.id)}
                    className="px-3 py-1.5 rounded-lg text-xs font-semibold border text-red-400"
                    style={{ borderColor: "rgba(248,113,113,0.4)" }}
                  >
                    Delete
                  </button>
                </div>
              )}
            </div>
          ))}
        </div>
      )}

      {editItem && (
        <div className="fixed inset-0 z-50 flex items-center justify-center bg-black/60 p-4">
          <form
            onSubmit={saveEdit}
            className="w-full max-w-lg rounded-2xl border p-6 space-y-4"
            style={{ backgroundColor: "var(--bg-secondary)", borderColor: "var(--border-color)" }}
          >
            <h3 className="text-lg font-bold">Edit Announcement</h3>
            <input
              required
              minLength={2}
              value={editTitle}
              onChange={(e) => setEditTitle(e.target.value)}
              className="w-full px-3 py-2 rounded-xl border text-sm"
              style={{ backgroundColor: "var(--bg-card)", borderColor: "var(--border-color)", color: "var(--text-main)" }}
            />
            <div className="grid grid-cols-3 gap-2">
              <select
                value={editCategory}
                onChange={(e) => setEditCategory(e.target.value)}
                className="px-3 py-2 rounded-xl border text-xs"
                style={{ backgroundColor: "var(--bg-card)", borderColor: "var(--border-color)", color: "var(--text-main)" }}
              >
                <option value="GENERAL">GENERAL</option>
                <option value="MAINTENANCE">MAINTENANCE</option>
                <option value="FEATURE">FEATURE</option>
                <option value="SECURITY">SECURITY</option>
              </select>
              <select
                value={editSeverity}
                onChange={(e) => setEditSeverity(e.target.value)}
                className="px-3 py-2 rounded-xl border text-xs"
                style={{ backgroundColor: "var(--bg-card)", borderColor: "var(--border-color)", color: "var(--text-main)" }}
              >
                <option value="INFO">INFO</option>
                <option value="WARNING">WARNING</option>
                <option value="CRITICAL">CRITICAL</option>
              </select>
              <select
                value={editStatus}
                onChange={(e) => setEditStatus(e.target.value)}
                className="px-3 py-2 rounded-xl border text-xs"
                style={{ backgroundColor: "var(--bg-card)", borderColor: "var(--border-color)", color: "var(--text-main)" }}
              >
                <option value="DRAFT">DRAFT</option>
                <option value="SCHEDULED">SCHEDULED</option>
                <option value="PUBLISHED">PUBLISHED</option>
                <option value="ARCHIVED">ARCHIVED</option>
              </select>
            </div>
            <textarea
              required
              minLength={2}
              rows={3}
              value={editMessage}
              onChange={(e) => setEditMessage(e.target.value)}
              className="w-full px-3 py-2 rounded-xl border text-sm"
              style={{ backgroundColor: "var(--bg-card)", borderColor: "var(--border-color)", color: "var(--text-main)" }}
            />
            <div className="flex justify-end gap-2">
              <button
                type="button"
                onClick={() => setEditItem(null)}
                className="px-4 py-2 rounded-xl border text-sm"
                style={{ borderColor: "var(--border-color)" }}
              >
                Cancel
              </button>
              <button
                type="submit"
                className="px-4 py-2 rounded-xl text-sm font-semibold"
                style={{ backgroundColor: "var(--primary)", color: "#00130E" }}
              >
                Save Changes
              </button>
            </div>
          </form>
        </div>
      )}

      <ConfirmModal
        open={Boolean(publishConfirm)}
        title="Publish Announcement"
        description="This will publish the announcement to all active JM Vertex Docs users."
        confirmLabel="Publish"
        onConfirm={() => void publishNow()}
        onCancel={() => setPublishConfirm(null)}
      />

      <ConfirmModal
        open={Boolean(deleteConfirm)}
        title="Delete Announcement"
        description="This will permanently remove this announcement."
        confirmLabel="Delete"
        danger
        onConfirm={() => void deleteAnnouncement()}
        onCancel={() => setDeleteConfirm(null)}
      />
    </div>
  );
};

export const SupportPage: React.FC = () => {
  const { hasPermission } = useAuth();
  const canManage = hasPermission("SUPPORT_MANAGE");
  const [items, setItems] = useState<any[]>([]);
  const [selected, setSelected] = useState<any>(null);
  const [replyText, setReplyText] = useState("");
  const [isInternalNote, setIsInternalNote] = useState(false);
  const [search, setSearch] = useState("");
  const [statusFilter, setStatusFilter] = useState("");
  const [priorityFilter, setPriorityFilter] = useState("");
  const [page, setPage] = useState(1);
  const [totalPages, setTotalPages] = useState(1);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState<string | null>(null);
  const [actionError, setActionError] = useState<string | null>(null);
  const [feedback, setFeedback] = useState<string | null>(null);

  const load = async (p = page) => {
    setLoading(true);
    setError(null);
    try {
      const qs = new URLSearchParams({
        page: String(p),
        limit: "20",
        ...(search.trim() ? { search: search.trim() } : {}),
        ...(statusFilter ? { status: statusFilter } : {}),
        ...(priorityFilter ? { priority: priorityFilter } : {}),
      });
      const res = await apiRequest(`/admin/support?${qs.toString()}`);
      setItems(res.data?.items || []);
      setTotalPages(Math.max(1, res.data?.totalPages || 1));
    } catch (err: any) {
      setError(err?.message || "Failed to load support tickets");
    } finally {
      setLoading(false);
    }
  };

  useEffect(() => {
    void load(page);
  }, [page, statusFilter, priorityFilter]);

  const openTicket = async (id: string) => {
    setActionError(null);
    try {
      const res = await apiRequest(`/admin/support/${id}`);
      setSelected(res.data);
    } catch (err: any) {
      setActionError(err?.message || "Failed to load ticket conversation");
    }
  };

  const updateTicketField = async (patch: { status?: string; priority?: string }) => {
    if (!selected) return;
    setActionError(null);
    setFeedback(null);
    try {
      await apiRequest(`/admin/support/${selected.id}`, {
        method: "PATCH",
        body: JSON.stringify(patch),
      });
      await openTicket(selected.id);
      await load(page);
      setFeedback("Support ticket updated.");
    } catch (err: any) {
      setActionError(err?.message || "Failed to update support ticket");
    }
  };

  const sendReply = async (e: React.FormEvent) => {
    e.preventDefault();
    if (!selected || !replyText.trim()) return;
    setActionError(null);
    setFeedback(null);
    try {
      await apiRequest(`/admin/support/${selected.id}/reply`, {
        method: "POST",
        body: JSON.stringify({ message: replyText.trim(), isInternalNote }),
      });
      setReplyText("");
      setIsInternalNote(false);
      await openTicket(selected.id);
      await load(page);
      setFeedback(isInternalNote ? "Internal note added." : "Reply sent to user.");
    } catch (err: any) {
      setActionError(err?.message || "Failed to send reply");
    }
  };

  if (loading && items.length === 0) return <LoadingSkeleton rows={4} />;
  if (error) return <ErrorBanner message={error} onRetry={() => void load(page)} />;

  return (
    <div className="space-y-4">
      {feedback && <SuccessBanner message={feedback} />}
      {actionError && <ErrorBanner message={actionError} />}

      <form
        onSubmit={(e) => {
          e.preventDefault();
          setPage(1);
          void load(1);
        }}
        className="flex flex-wrap items-center gap-2"
      >
        <input
          value={search}
          onChange={(e) => setSearch(e.target.value)}
          placeholder="Search subject or email..."
          className="px-3 py-1.5 rounded-xl border text-xs flex-1 min-w-[200px]"
          style={{ backgroundColor: "var(--bg-card)", borderColor: "var(--border-color)", color: "var(--text-main)" }}
        />
        <select
          aria-label="Support Status Filter"
          value={statusFilter}
          onChange={(e) => {
            setStatusFilter(e.target.value);
            setPage(1);
          }}
          className="px-3 py-1.5 rounded-xl border text-xs"
          style={{ backgroundColor: "var(--bg-card)", borderColor: "var(--border-color)", color: "var(--text-main)" }}
        >
          <option value="">All Statuses</option>
          <option value="OPEN">OPEN</option>
          <option value="IN_PROGRESS">IN_PROGRESS</option>
          <option value="WAITING_USER">WAITING_USER</option>
          <option value="RESOLVED">RESOLVED</option>
          <option value="CLOSED">CLOSED</option>
        </select>
        <select
          aria-label="Support Priority Filter"
          value={priorityFilter}
          onChange={(e) => {
            setPriorityFilter(e.target.value);
            setPage(1);
          }}
          className="px-3 py-1.5 rounded-xl border text-xs"
          style={{ backgroundColor: "var(--bg-card)", borderColor: "var(--border-color)", color: "var(--text-main)" }}
        >
          <option value="">All Priorities</option>
          <option value="LOW">LOW</option>
          <option value="MEDIUM">MEDIUM</option>
          <option value="HIGH">HIGH</option>
          <option value="URGENT">URGENT</option>
        </select>
        <button
          type="submit"
          className="px-3 py-1.5 rounded-lg text-xs font-semibold"
          style={{ backgroundColor: "var(--primary)", color: "#00130E" }}
        >
          Search
        </button>
        <button
          type="button"
          onClick={() => void load(page)}
          className="px-3 py-1.5 rounded-lg text-xs font-semibold border"
          style={{ backgroundColor: "var(--bg-card)", borderColor: "var(--border-color)" }}
        >
          Refresh
        </button>
      </form>

      <div className="grid grid-cols-1 lg:grid-cols-2 gap-6">
        <div className="space-y-3">
          {items.length === 0 ? (
            <EmptyState title="No support tickets found" />
          ) : (
            items.map((t) => (
              <button
                key={t.id}
                onClick={() => void openTicket(t.id)}
                className="w-full text-left rounded-xl border p-4 block"
                style={{
                  backgroundColor: "var(--bg-card)",
                  borderColor: selected?.id === t.id ? "var(--primary)" : "var(--border-color)",
                }}
              >
                <div className="flex justify-between items-center gap-2">
                  <span className="font-semibold text-sm">{t.subject}</span>
                  <StatusBadge status={t.status} />
                </div>
                <div className="text-xs mt-1" style={{ color: "var(--text-secondary)" }}>
                  {t.userEmail} • {t.category} • Priority: {t.priority}
                </div>
              </button>
            ))
          )}
          {totalPages > 1 && (
            <div className="flex items-center justify-between text-xs pt-2">
              <button
                type="button"
                disabled={page <= 1}
                onClick={() => setPage((p) => Math.max(1, p - 1))}
                className="px-3 py-1 rounded-lg border disabled:opacity-40"
                style={{ borderColor: "var(--border-color)" }}
              >
                Previous
              </button>
              <span style={{ color: "var(--text-secondary)" }}>
                Page {page} of {totalPages}
              </span>
              <button
                type="button"
                disabled={page >= totalPages}
                onClick={() => setPage((p) => p + 1)}
                className="px-3 py-1 rounded-lg border disabled:opacity-40"
                style={{ borderColor: "var(--border-color)" }}
              >
                Next
              </button>
            </div>
          )}
        </div>

        <div
          className="rounded-xl border p-4"
          style={{ backgroundColor: "var(--bg-card)", borderColor: "var(--border-color)" }}
        >
          {!selected ? (
            <EmptyState title="Select a ticket to view conversation" />
          ) : (
            <div className="space-y-4">
              <div className="flex flex-wrap justify-between items-center gap-2">
                <h3 className="font-bold">{selected.subject}</h3>
                {canManage && (
                  <div className="flex items-center gap-2">
                    <select
                      aria-label="Ticket Priority"
                      value={selected.priority}
                      onChange={(e) => void updateTicketField({ priority: e.target.value })}
                      className="px-2 py-1 rounded-lg border text-xs"
                      style={{ backgroundColor: "var(--bg-secondary)", borderColor: "var(--border-color)", color: "var(--text-main)" }}
                    >
                      <option value="LOW">LOW</option>
                      <option value="MEDIUM">MEDIUM</option>
                      <option value="HIGH">HIGH</option>
                      <option value="URGENT">URGENT</option>
                    </select>
                    <select
                      aria-label="Ticket Status"
                      value={selected.status}
                      onChange={(e) => void updateTicketField({ status: e.target.value })}
                      className="px-2 py-1 rounded-lg border text-xs"
                      style={{ backgroundColor: "var(--bg-secondary)", borderColor: "var(--border-color)", color: "var(--text-main)" }}
                    >
                      <option value="OPEN">OPEN</option>
                      <option value="IN_PROGRESS">IN_PROGRESS</option>
                      <option value="WAITING_USER">WAITING_USER</option>
                      <option value="RESOLVED">RESOLVED</option>
                      <option value="CLOSED">CLOSED</option>
                    </select>
                  </div>
                )}
              </div>
              <div className="space-y-2 max-h-72 overflow-y-auto">
                {(selected.messages || []).map((m: any) => (
                  <div
                    key={m.id}
                    className="rounded-lg p-3 text-sm border"
                    style={{ backgroundColor: "var(--bg-secondary)", borderColor: "var(--border-color)" }}
                  >
                    <div className="text-xs font-semibold mb-1" style={{ color: "var(--primary)" }}>
                      {m.senderRole} {m.isInternalNote ? "(Internal Note)" : ""} • {new Date(m.createdAt).toLocaleString()}
                    </div>
                    <div>{m.message}</div>
                  </div>
                ))}
              </div>
              {canManage && (
                <form onSubmit={sendReply} className="space-y-2">
                  <div className="flex gap-2">
                    <input
                      value={replyText}
                      onChange={(e) => setReplyText(e.target.value)}
                      placeholder="Write a reply..."
                      className="flex-1 px-3 py-2 rounded-xl border text-sm"
                      style={{ backgroundColor: "var(--bg-secondary)", borderColor: "var(--border-color)", color: "var(--text-main)" }}
                    />
                    <button
                      type="submit"
                      className="px-4 py-2 rounded-xl text-sm font-semibold"
                      style={{ backgroundColor: "var(--primary)", color: "#00130E" }}
                    >
                      Reply
                    </button>
                  </div>
                  <label className="flex items-center gap-2 text-xs cursor-pointer" style={{ color: "var(--text-secondary)" }}>
                    <input
                      type="checkbox"
                      checked={isInternalNote}
                      onChange={(e) => setIsInternalNote(e.target.checked)}
                    />
                    <span>Internal admin note (hidden from user)</span>
                  </label>
                </form>
              )}
            </div>
          )}
        </div>
      </div>
    </div>
  );
};

export const RolesPage: React.FC = () => {
  const { user, hasPermission } = useAuth();
  const isSuperAdmin = ["SUPER_ADMIN", "MAIN_ADMIN"].includes(
    (user?.role || "").toUpperCase()
  );
  const canManageRoles = isSuperAdmin && hasPermission("ROLES_MANAGE");

  const [data, setData] = useState<any>(null);
  const [admins, setAdmins] = useState<any[]>([]);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState<string | null>(null);
  const [feedback, setFeedback] = useState<string | null>(null);

  // Create Administrator modal state
  const [createOpen, setCreateOpen] = useState(false);
  const [fullName, setFullName] = useState("");
  const [email, setEmail] = useState("");
  const [password, setPassword] = useState("");
  const [role, setRole] = useState<"OPERATIONS_ADMIN" | "FINANCE_ADMIN" | "SUPPORT_ADMIN">(
    "OPERATIONS_ADMIN"
  );
  const [createPerms, setCreatePerms] = useState<string[]>([]);
  const [createError, setCreateError] = useState<string | null>(null);
  const [submitting, setSubmitting] = useState(false);

  // Edit Permissions modal state
  const [editTarget, setEditTarget] = useState<any | null>(null);
  const [editPerms, setEditPerms] = useState<string[]>([]);
  const [editError, setEditError] = useState<string | null>(null);

  // Edit Admin details modal state
  const [detailsTarget, setDetailsTarget] = useState<any | null>(null);
  const [detailsName, setDetailsName] = useState("");
  const [detailsActive, setDetailsActive] = useState(true);
  const [detailsError, setDetailsError] = useState<string | null>(null);

  const baselineForRole = (rolesList: any[], targetRole: string): string[] => {
    const found = (rolesList || []).find(
      (r: any) => String(r.role || "").toUpperCase() === targetRole.toUpperCase()
    );
    return Array.isArray(found?.permissions) ? found.permissions : [];
  };

  const load = async () => {
    setLoading(true);
    setError(null);
    try {
      const rolesRes = await apiRequest("/admin/roles");
      const rolesData = rolesRes.data;
      setData(rolesData);

      let loadedAdmins: any[] | null = null;
      try {
        const adminsRes = await apiRequest("/admin/admins");
        if (Array.isArray(adminsRes?.data?.items) && adminsRes.data.items.length > 0) {
          loadedAdmins = adminsRes.data.items;
        }
      } catch {
        // Fall back to /admin/users if /admin/admins is unavailable
      }

      if (!loadedAdmins && (hasPermission("USERS_VIEW") || canManageRoles)) {
        const usersRes = await apiRequest("/admin/users?limit=50");
        const allUsers = usersRes.data?.items || [];
        loadedAdmins = allUsers.filter((u: any) => String(u.role || "").toUpperCase() !== "USER");
      }
      setAdmins(loadedAdmins || []);
    } catch (err: any) {
      setError(err?.message || "Failed to load roles matrix");
    } finally {
      setLoading(false);
    }
  };

  useEffect(() => {
    void load();
  }, []);

  const openCreateModal = () => {
    const baseline = baselineForRole(data?.roles || [], "OPERATIONS_ADMIN");
    setFullName("");
    setEmail("");
    setPassword("");
    setRole("OPERATIONS_ADMIN");
    setCreatePerms(baseline);
    setCreateError(null);
    setCreateOpen(true);
  };

  const handleRoleChange = (
    nextRole: "OPERATIONS_ADMIN" | "FINANCE_ADMIN" | "SUPPORT_ADMIN"
  ) => {
    setRole(nextRole);
    setCreatePerms(baselineForRole(data?.roles || [], nextRole));
  };

  const handleCreateSubmit = async (e: React.FormEvent) => {
    e.preventDefault();
    setCreateError(null);
    if (fullName.trim().length < 2 || !email.includes("@") || password.length < 8) {
      setCreateError("Provide valid full name, email, and password (minimum 8 characters).");
      return;
    }

    setSubmitting(true);
    try {
      await apiRequest("/admin/admins", {
        method: "POST",
        body: JSON.stringify({
          fullName: fullName.trim(),
          email: email.trim(),
          password,
          role,
          permissions: createPerms,
        }),
      });
      setPassword("");
      setCreateOpen(false);
      setFeedback(`Created ${role} administrator (${email.trim()}).`);
      await load();
    } catch (err: any) {
      setCreateError(err?.message || "Failed to create administrator");
    } finally {
      setSubmitting(false);
    }
  };

  const openEditPermissions = (admin: any) => {
    const baseline = baselineForRole(data?.roles || [], admin.role);
    const current = admin.useCustomPermissions && Array.isArray(admin.customPermissions)
      ? admin.customPermissions.filter((p: string) => baseline.includes(p))
      : baseline;
    setEditTarget(admin);
    setEditPerms(current);
    setEditError(null);
  };

  const handleEditSubmit = async (e: React.FormEvent) => {
    e.preventDefault();
    if (!editTarget) return;
    setSubmitting(true);
    setEditError(null);
    try {
      await apiRequest(`/admin/admins/${editTarget.id}/permissions`, {
        method: "PATCH",
        body: JSON.stringify({
          permissions: editPerms,
          useCustomPermissions: true,
        }),
      });
      setFeedback(`Updated restricted permissions for ${editTarget.email}.`);
      setEditTarget(null);
      await load();
    } catch (err: any) {
      setEditError(err?.message || "Failed to update permissions");
    } finally {
      setSubmitting(false);
    }
  };

  const handleResetBaseline = async () => {
    if (!editTarget) return;
    const baseline = baselineForRole(data?.roles || [], editTarget.role);
    setSubmitting(true);
    setEditError(null);
    try {
      await apiRequest(`/admin/admins/${editTarget.id}/permissions`, {
        method: "PATCH",
        body: JSON.stringify({
          permissions: baseline,
          useCustomPermissions: false,
        }),
      });
      setFeedback(`Reset ${editTarget.email} to ${editTarget.role} baseline permissions.`);
      setEditTarget(null);
      await load();
    } catch (err: any) {
      setEditError(err?.message || "Failed to reset permissions");
    } finally {
      setSubmitting(false);
    }
  };

  const openEditDetails = (admin: any) => {
    setDetailsTarget(admin);
    setDetailsName(admin.fullName || "");
    setDetailsActive(Boolean(admin.isActive));
    setDetailsError(null);
  };

  const handleDetailsSubmit = async (e: React.FormEvent) => {
    e.preventDefault();
    if (!detailsTarget) return;
    if (detailsName.trim().length < 2) {
      setDetailsError("Full name must be at least 2 characters.");
      return;
    }
    setSubmitting(true);
    setDetailsError(null);
    try {
      await apiRequest(`/admin/admins/${detailsTarget.id}`, {
        method: "PATCH",
        body: JSON.stringify({
          fullName: detailsName.trim(),
          isActive: detailsActive,
        }),
      });
      setFeedback(`Updated administrator ${detailsTarget.email}.`);
      setDetailsTarget(null);
      await load();
    } catch (err: any) {
      setDetailsError(err?.message || "Failed to update administrator details");
    } finally {
      setSubmitting(false);
    }
  };

  if (loading) return <LoadingSkeleton rows={4} />;
  if (error) return <ErrorBanner message={error} onRetry={() => void load()} />;

  return (
    <div className="space-y-6">
      {feedback && <SuccessBanner message={feedback} />}

      <div className="flex flex-wrap items-center justify-between gap-3">
        <div>
          <h2 className="text-lg font-bold">Admin Management & Role Matrix</h2>
          <p className="text-xs" style={{ color: "var(--text-secondary)" }}>
            Manage restricted administrator accounts and review role permission baselines.
          </p>
        </div>
        <div className="flex gap-2">
          <button
            type="button"
            onClick={() => void load()}
            className="px-3 py-2 rounded-xl border text-xs font-semibold"
            style={{ backgroundColor: "var(--bg-card)", borderColor: "var(--border-color)" }}
          >
            Refresh
          </button>
          {canManageRoles && (
            <button
              onClick={openCreateModal}
              className="px-4 py-2 rounded-xl text-sm font-semibold"
              style={{ backgroundColor: "var(--primary)", color: "#00130E" }}
            >
              Create Administrator
            </button>
          )}
        </div>
      </div>

      {/* Active Administrators List */}
      <div
        className="rounded-xl border overflow-hidden"
        style={{ backgroundColor: "var(--bg-card)", borderColor: "var(--border-color)" }}
      >
        <div
          className="px-4 py-3 border-b font-semibold text-sm"
          style={{ borderColor: "var(--border-color)" }}
        >
          Administrators ({admins.length})
        </div>
        {admins.length === 0 ? (
          <div className="p-4">
            <EmptyState title="No administrators found" />
          </div>
        ) : (
          <div className="divide-y" style={{ borderColor: "var(--border-color)" }}>
            {admins.map((admin: any) => {
              const isTargetSuper = ["SUPER_ADMIN", "MAIN_ADMIN"].includes(
                String(admin.role || "").toUpperCase()
              );
              return (
                <div
                  key={admin.id}
                  className="p-4 flex flex-wrap items-center justify-between gap-3"
                >
                  <div>
                    <div className="font-semibold text-sm">
                      {admin.fullName || admin.email}
                    </div>
                    <div className="text-xs" style={{ color: "var(--text-secondary)" }}>
                      {admin.email} • <span className="font-mono">{admin.role}</span>
                      {admin.useCustomPermissions ? " • Restricted" : ""}
                    </div>
                  </div>
                  <div className="flex items-center gap-2">
                    <StatusBadge status={admin.isActive ? "ACTIVE" : "SUSPENDED"} />
                    {canManageRoles && !isTargetSuper && (
                      <>
                        <button
                          onClick={() => openEditDetails(admin)}
                          className="px-3 py-1.5 rounded-lg border text-xs font-medium"
                          style={{ borderColor: "var(--border-color)" }}
                        >
                          Edit Details
                        </button>
                        <button
                          onClick={() => openEditPermissions(admin)}
                          className="px-3 py-1.5 rounded-lg border text-xs font-medium"
                          style={{ borderColor: "var(--border-color)" }}
                        >
                          Edit Permissions
                        </button>
                      </>
                    )}
                  </div>
                </div>
              );
            })}
          </div>
        )}
      </div>

      {/* Role Permission Matrix */}
      <div className="grid grid-cols-1 md:grid-cols-2 gap-4">
        {(data?.roles || []).map((r: any) => (
          <div
            key={r.role}
            className="rounded-xl border p-4 space-y-2"
            style={{ backgroundColor: "var(--bg-card)", borderColor: "var(--border-color)" }}
          >
            <div className="font-bold" style={{ color: "var(--primary)" }}>
              {r.label} ({r.role})
            </div>
            <p className="text-xs" style={{ color: "var(--text-secondary)" }}>
              {r.description}
            </p>
            <div className="flex flex-wrap gap-1.5 pt-2">
              {(r.permissions || []).map((p: string) => (
                <span
                  key={p}
                  className="text-[11px] font-mono px-2 py-0.5 rounded border"
                  style={{ borderColor: "var(--border-color)", color: "var(--text-main)" }}
                >
                  {p}
                </span>
              ))}
            </div>
          </div>
        ))}
      </div>

      {/* Create Administrator Modal */}
      {createOpen && (
        <div className="fixed inset-0 z-50 flex items-center justify-center bg-black/60 p-4">
          <form
            onSubmit={handleCreateSubmit}
            className="w-full max-w-lg rounded-2xl border p-6 space-y-4 max-h-[90vh] overflow-y-auto"
            style={{ backgroundColor: "var(--bg-secondary)", borderColor: "var(--border-color)" }}
          >
            <h3 className="text-lg font-bold">Create Administrator</h3>
            {createError && <ErrorBanner message={createError} />}

            <div className="space-y-3">
              <div>
                <label className="block text-xs font-medium mb-1">Full Name</label>
                <input
                  type="text"
                  required
                  value={fullName}
                  onChange={(e) => setFullName(e.target.value)}
                  placeholder="Administrator Name"
                  className="w-full px-3 py-2 rounded-xl border text-sm bg-transparent"
                  style={{ borderColor: "var(--border-color)" }}
                />
              </div>
              <div>
                <label className="block text-xs font-medium mb-1">Email</label>
                <input
                  type="email"
                  required
                  value={email}
                  onChange={(e) => setEmail(e.target.value)}
                  placeholder="admin@example.com"
                  className="w-full px-3 py-2 rounded-xl border text-sm bg-transparent"
                  style={{ borderColor: "var(--border-color)" }}
                />
              </div>
              <div>
                <label className="block text-xs font-medium mb-1">Initial Password</label>
                <input
                  type="password"
                  required
                  minLength={8}
                  value={password}
                  onChange={(e) => setPassword(e.target.value)}
                  placeholder="Minimum 8 characters"
                  className="w-full px-3 py-2 rounded-xl border text-sm bg-transparent"
                  style={{ borderColor: "var(--border-color)" }}
                />
              </div>
              <div>
                <label className="block text-xs font-medium mb-1">Role</label>
                <select
                  aria-label="Admin Role"
                  value={role}
                  onChange={(e) =>
                    handleRoleChange(
                      e.target.value as "OPERATIONS_ADMIN" | "FINANCE_ADMIN" | "SUPPORT_ADMIN"
                    )
                  }
                  className="w-full px-3 py-2 rounded-xl border text-sm"
                  style={{ backgroundColor: "var(--bg-card)", borderColor: "var(--border-color)" }}
                >
                  <option value="OPERATIONS_ADMIN">OPERATIONS_ADMIN</option>
                  <option value="FINANCE_ADMIN">FINANCE_ADMIN</option>
                  <option value="SUPPORT_ADMIN">SUPPORT_ADMIN</option>
                </select>
              </div>
              <div>
                <div className="text-xs font-medium mb-1.5">
                  Restricted Permissions ({role} baseline)
                </div>
                <div className="grid grid-cols-1 sm:grid-cols-2 gap-1.5">
                  {baselineForRole(data?.roles || [], role).map((perm) => (
                    <label
                      key={perm}
                      className="flex items-center gap-2 text-xs font-mono cursor-pointer"
                    >
                      <input
                        type="checkbox"
                        checked={createPerms.includes(perm)}
                        onChange={(e) => {
                          if (e.target.checked) {
                            setCreatePerms((prev) => [...prev, perm]);
                          } else {
                            setCreatePerms((prev) => prev.filter((p) => p !== perm));
                          }
                        }}
                      />
                      <span>{perm}</span>
                    </label>
                  ))}
                </div>
              </div>
            </div>

            <div className="flex justify-end gap-2 pt-2">
              <button
                type="button"
                disabled={submitting}
                onClick={() => {
                  setPassword("");
                  setCreateOpen(false);
                }}
                className="px-4 py-2 rounded-xl border text-sm"
                style={{ borderColor: "var(--border-color)" }}
              >
                Cancel
              </button>
              <button
                type="submit"
                disabled={submitting}
                className="px-4 py-2 rounded-xl text-sm font-semibold"
                style={{ backgroundColor: "var(--primary)", color: "#00130E" }}
              >
                {submitting ? "Creating..." : "Create Admin"}
              </button>
            </div>
          </form>
        </div>
      )}

      {/* Edit Permissions Modal */}
      {editTarget && (
        <div className="fixed inset-0 z-50 flex items-center justify-center bg-black/60 p-4">
          <form
            onSubmit={handleEditSubmit}
            className="w-full max-w-lg rounded-2xl border p-6 space-y-4 max-h-[90vh] overflow-y-auto"
            style={{ backgroundColor: "var(--bg-secondary)", borderColor: "var(--border-color)" }}
          >
            <h3 className="text-lg font-bold">Edit Permissions: {editTarget.email}</h3>
            <p className="text-xs font-mono" style={{ color: "var(--text-secondary)" }}>
              Role: {editTarget.role}
            </p>
            {editError && <ErrorBanner message={editError} />}

            <div className="grid grid-cols-1 sm:grid-cols-2 gap-1.5">
              {baselineForRole(data?.roles || [], editTarget.role).map((perm) => (
                <label
                  key={perm}
                  className="flex items-center gap-2 text-xs font-mono cursor-pointer"
                >
                  <input
                    type="checkbox"
                    checked={editPerms.includes(perm)}
                    onChange={(e) => {
                      if (e.target.checked) {
                        setEditPerms((prev) => [...prev, perm]);
                      } else {
                        setEditPerms((prev) => prev.filter((p) => p !== perm));
                      }
                    }}
                  />
                  <span>{perm}</span>
                </label>
              ))}
            </div>

            <div className="flex flex-wrap justify-between gap-2 pt-2">
              <button
                type="button"
                disabled={submitting}
                onClick={() => void handleResetBaseline()}
                className="px-3 py-2 rounded-xl border text-xs font-medium"
                style={{ borderColor: "var(--border-color)" }}
              >
                Reset to Baseline
              </button>
              <div className="flex gap-2">
                <button
                  type="button"
                  disabled={submitting}
                  onClick={() => setEditTarget(null)}
                  className="px-4 py-2 rounded-xl border text-sm"
                  style={{ borderColor: "var(--border-color)" }}
                >
                  Cancel
                </button>
                <button
                  type="submit"
                  disabled={submitting}
                  className="px-4 py-2 rounded-xl text-sm font-semibold"
                  style={{ backgroundColor: "var(--primary)", color: "#00130E" }}
                >
                  {submitting ? "Saving..." : "Save Permissions"}
                </button>
              </div>
            </div>
          </form>
        </div>
      )}

      {/* Edit Admin Details Modal */}
      {detailsTarget && (
        <div className="fixed inset-0 z-50 flex items-center justify-center bg-black/60 p-4">
          <form
            onSubmit={handleDetailsSubmit}
            className="w-full max-w-md rounded-2xl border p-6 space-y-4"
            style={{ backgroundColor: "var(--bg-secondary)", borderColor: "var(--border-color)" }}
          >
            <h3 className="text-lg font-bold">Edit Administrator: {detailsTarget.email}</h3>
            {detailsError && <ErrorBanner message={detailsError} />}
            <div>
              <label className="block text-xs font-medium mb-1">Full Name</label>
              <input
                type="text"
                required
                value={detailsName}
                onChange={(e) => setDetailsName(e.target.value)}
                className="w-full px-3 py-2 rounded-xl border text-sm bg-transparent"
                style={{ borderColor: "var(--border-color)" }}
              />
            </div>
            <label className="flex items-center gap-2 text-sm cursor-pointer">
              <input
                type="checkbox"
                checked={detailsActive}
                onChange={(e) => setDetailsActive(e.target.checked)}
              />
              <span>Account Active</span>
            </label>
            <div className="flex justify-end gap-2 pt-2">
              <button
                type="button"
                disabled={submitting}
                onClick={() => setDetailsTarget(null)}
                className="px-4 py-2 rounded-xl border text-sm"
                style={{ borderColor: "var(--border-color)" }}
              >
                Cancel
              </button>
              <button
                type="submit"
                disabled={submitting}
                className="px-4 py-2 rounded-xl text-sm font-semibold"
                style={{ backgroundColor: "var(--primary)", color: "#00130E" }}
              >
                {submitting ? "Saving..." : "Save Details"}
              </button>
            </div>
          </form>
        </div>
      )}
    </div>
  );
};

export const AuditLogsPage: React.FC = () => {
  const [view, setView] = useState<"audit" | "login">("audit");
  const [items, setItems] = useState<any[]>([]);
  const [loginItems, setLoginItems] = useState<any[]>([]);
  const [search, setSearch] = useState("");
  const [actionFilter, setActionFilter] = useState("");
  const [resultFilter, setResultFilter] = useState("");
  const [successFilter, setSuccessFilter] = useState("");
  const [page, setPage] = useState(1);
  const [totalPages, setTotalPages] = useState(1);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState<string | null>(null);

  const load = async (activeView = view, p = page) => {
    setLoading(true);
    setError(null);
    try {
      if (activeView === "audit") {
        const qs = new URLSearchParams({
          page: String(p),
          limit: "25",
          ...(search.trim() ? { search: search.trim() } : {}),
          ...(actionFilter.trim() ? { action: actionFilter.trim() } : {}),
          ...(resultFilter ? { result: resultFilter } : {}),
        });
        const res = await apiRequest(`/admin/audit-logs?${qs.toString()}`);
        setItems(res.data?.items || []);
        setTotalPages(Math.max(1, res.data?.totalPages || 1));
      } else {
        const qs = new URLSearchParams({
          page: String(p),
          limit: "25",
          ...(successFilter ? { success: successFilter } : {}),
        });
        const res = await apiRequest(`/admin/login-history?${qs.toString()}`);
        setLoginItems(res.data?.items || []);
        setTotalPages(Math.max(1, res.data?.totalPages || 1));
      }
    } catch (err: any) {
      setError(
        err?.message ||
          (activeView === "audit" ? "Failed to load audit logs" : "Failed to load login history")
      );
    } finally {
      setLoading(false);
    }
  };

  useEffect(() => {
    void load(view, page);
  }, [view, page, resultFilter, successFilter]);

  const formatLoginEvent = (row: any) => {
    if (row.failureReason === "LOGOUT") return "LOGOUT";
    return row.success ? "LOGIN" : "LOGIN_FAILED";
  };

  return (
    <div className="space-y-4">
      <div className="flex flex-wrap items-center justify-between gap-2">
        <div className="flex gap-2">
          <button
            type="button"
            onClick={() => {
              setPage(1);
              setView("audit");
            }}
            className="px-3 py-1.5 rounded-lg text-xs font-semibold border"
            style={{
              backgroundColor: view === "audit" ? "var(--primary)" : "var(--bg-card)",
              borderColor: "var(--border-color)",
              color: view === "audit" ? "#00130E" : "var(--text-main)",
            }}
          >
            All Audit Logs
          </button>
          <button
            type="button"
            onClick={() => {
              setPage(1);
              setView("login");
            }}
            className="px-3 py-1.5 rounded-lg text-xs font-semibold border"
            style={{
              backgroundColor: view === "login" ? "var(--primary)" : "var(--bg-card)",
              borderColor: "var(--border-color)",
              color: view === "login" ? "#00130E" : "var(--text-main)",
            }}
          >
            Login History
          </button>
        </div>

        <button
          type="button"
          onClick={() => void load(view, page)}
          className="px-3 py-1.5 rounded-lg text-xs font-semibold border"
          style={{
            backgroundColor: "var(--bg-card)",
            borderColor: "var(--border-color)",
            color: "var(--text-main)",
          }}
        >
          Refresh
        </button>
      </div>

      {view === "audit" ? (
        <form
          onSubmit={(e) => {
            e.preventDefault();
            setPage(1);
            void load("audit", 1);
          }}
          className="flex flex-wrap gap-2"
        >
          <input
            value={search}
            onChange={(e) => setSearch(e.target.value)}
            placeholder="Search actor or target..."
            className="px-3 py-1.5 rounded-xl border text-xs flex-1 min-w-[180px]"
            style={{ backgroundColor: "var(--bg-card)", borderColor: "var(--border-color)", color: "var(--text-main)" }}
          />
          <input
            value={actionFilter}
            onChange={(e) => setActionFilter(e.target.value)}
            placeholder="Filter action (e.g. ADMIN_CREATE)"
            className="px-3 py-1.5 rounded-xl border text-xs w-52"
            style={{ backgroundColor: "var(--bg-card)", borderColor: "var(--border-color)", color: "var(--text-main)" }}
          />
          <select
            aria-label="Audit Result Filter"
            value={resultFilter}
            onChange={(e) => {
              setResultFilter(e.target.value);
              setPage(1);
            }}
            className="px-3 py-1.5 rounded-xl border text-xs"
            style={{ backgroundColor: "var(--bg-card)", borderColor: "var(--border-color)", color: "var(--text-main)" }}
          >
            <option value="">All Results</option>
            <option value="SUCCESS">SUCCESS</option>
            <option value="FAILED">FAILED</option>
            <option value="DENIED">DENIED</option>
          </select>
          <button
            type="submit"
            className="px-3 py-1.5 rounded-lg text-xs font-semibold"
            style={{ backgroundColor: "var(--primary)", color: "#00130E" }}
          >
            Apply
          </button>
        </form>
      ) : (
        <div className="flex flex-wrap gap-2">
          <select
            aria-label="Login Outcome Filter"
            value={successFilter}
            onChange={(e) => {
              setSuccessFilter(e.target.value);
              setPage(1);
            }}
            className="px-3 py-1.5 rounded-xl border text-xs"
            style={{ backgroundColor: "var(--bg-card)", borderColor: "var(--border-color)", color: "var(--text-main)" }}
          >
            <option value="">All Events</option>
            <option value="true">Authenticated / Logout</option>
            <option value="false">Failed Logins Only</option>
          </select>
        </div>
      )}

      {loading ? (
        <LoadingSkeleton rows={6} />
      ) : error ? (
        <ErrorBanner message={error} onRetry={() => void load(view)} />
      ) : view === "audit" ? (
        items.length === 0 ? (
          <EmptyState title="No audit logs recorded" />
        ) : (
          <div
            className="rounded-xl border overflow-x-auto"
            style={{ backgroundColor: "var(--bg-card)", borderColor: "var(--border-color)" }}
          >
            <table className="w-full text-sm text-left">
              <thead>
                <tr className="border-b text-xs uppercase" style={{ borderColor: "var(--border-color)", color: "var(--text-secondary)" }}>
                  <th className="p-3">Actor</th>
                  <th className="p-3">Role</th>
                  <th className="p-3">Action</th>
                  <th className="p-3">Result</th>
                  <th className="p-3">Timestamp</th>
                </tr>
              </thead>
              <tbody>
                {items.map((l) => (
                  <tr key={l.id} className="border-b" style={{ borderColor: "var(--border-color)" }}>
                    <td className="p-3">{l.actorEmail}</td>
                    <td className="p-3 font-mono text-xs">{l.actorRole}</td>
                    <td className="p-3 font-mono text-xs">{l.action}</td>
                    <td className="p-3"><StatusBadge status={l.result} /></td>
                    <td className="p-3 text-xs" style={{ color: "var(--text-secondary)" }}>
                      {new Date(l.createdAt).toLocaleString()}
                    </td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        )
      ) : loginItems.length === 0 ? (
        <EmptyState title="No login history recorded" />
      ) : (
        <div
          className="rounded-xl border overflow-x-auto"
          style={{ backgroundColor: "var(--bg-card)", borderColor: "var(--border-color)" }}
        >
          <table className="w-full text-sm text-left">
            <thead>
              <tr className="border-b text-xs uppercase" style={{ borderColor: "var(--border-color)", color: "var(--text-secondary)" }}>
                <th className="p-3">Event</th>
                <th className="p-3">Email</th>
                <th className="p-3">Role</th>
                <th className="p-3">Details</th>
                <th className="p-3">IP</th>
                <th className="p-3">Timestamp</th>
              </tr>
            </thead>
            <tbody>
              {loginItems.map((h) => (
                <tr key={h.id} className="border-b" style={{ borderColor: "var(--border-color)" }}>
                  <td className="p-3"><StatusBadge status={formatLoginEvent(h)} /></td>
                  <td className="p-3">{h.email}</td>
                  <td className="p-3 font-mono text-xs">{h.role || "-"}</td>
                  <td className="p-3 text-xs" style={{ color: "var(--text-secondary)" }}>
                    {h.failureReason === "LOGOUT"
                      ? "Signed out"
                      : h.success
                      ? "Authenticated"
                      : h.failureReason || "Failed"}
                  </td>
                  <td className="p-3 font-mono text-xs" style={{ color: "var(--text-secondary)" }}>
                    {h.ipAddress || "-"}
                  </td>
                  <td className="p-3 text-xs" style={{ color: "var(--text-secondary)" }}>
                    {new Date(h.createdAt).toLocaleString()}
                  </td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      )}

      {totalPages > 1 && (
        <div className="flex items-center justify-between text-xs pt-2">
          <button
            type="button"
            disabled={page <= 1}
            onClick={() => setPage((p) => Math.max(1, p - 1))}
            className="px-3 py-1 rounded-lg border disabled:opacity-40"
            style={{ borderColor: "var(--border-color)" }}
          >
            Previous
          </button>
          <span style={{ color: "var(--text-secondary)" }}>
            Page {page} of {totalPages}
          </span>
          <button
            type="button"
            disabled={page >= totalPages}
            onClick={() => setPage((p) => p + 1)}
            className="px-3 py-1 rounded-lg border disabled:opacity-40"
            style={{ borderColor: "var(--border-color)" }}
          >
            Next
          </button>
        </div>
      )}
    </div>
  );
};

export const SettingsPage: React.FC = () => {
  const { user, refreshUser, hasPermission } = useAuth();
  const canManageSystem = hasPermission("SETTINGS_SYSTEM_MANAGE");
  const { theme, setTheme } = useTheme();
  const [newEmail, setNewEmail] = useState("");
  const [emailPassword, setEmailPassword] = useState("");
  const [currentPassword, setCurrentPassword] = useState("");
  const [newPassword, setNewPassword] = useState("");
  const [maintenanceEnabled, setMaintenanceEnabled] = useState(false);
  const [maintenanceMessage, setMaintenanceMessage] = useState("");
  const [feedback, setFeedback] = useState<string | null>(null);
  const [error, setError] = useState<string | null>(null);

  useEffect(() => {
    if (!canManageSystem) return;
    void apiRequest("/admin/settings/system")
      .then((res) => {
        if (res.data) {
          setMaintenanceEnabled(Boolean(res.data.maintenanceBannerEnabled));
          setMaintenanceMessage(res.data.maintenanceMessage || "");
        }
      })
      .catch(() => {
        // Keep defaults if settings endpoint is unreachable in tests
      });
  }, [canManageSystem]);

  const handleEmailChange = async (e: React.FormEvent) => {
    e.preventDefault();
    setError(null);
    setFeedback(null);
    try {
      await apiRequest("/admin/settings/email", {
        method: "PATCH",
        body: JSON.stringify({ newEmail, currentPassword: emailPassword }),
      });
      setNewEmail("");
      setEmailPassword("");
      await refreshUser();
      setFeedback("Administrator login email updated.");
    } catch (err: any) {
      setError(err?.message || "Failed to update email");
    }
  };

  const handlePasswordChange = async (e: React.FormEvent) => {
    e.preventDefault();
    setError(null);
    setFeedback(null);
    try {
      await apiRequest("/admin/settings/password", {
        method: "PATCH",
        body: JSON.stringify({ currentPassword, newPassword }),
      });
      setCurrentPassword("");
      setNewPassword("");
      setFeedback("Password updated and old sessions revoked.");
    } catch (err: any) {
      setError(err?.message || "Failed to update password");
    }
  };

  const handleSystemSettingsSave = async (e: React.FormEvent) => {
    e.preventDefault();
    setError(null);
    setFeedback(null);
    try {
      await apiRequest("/admin/settings/system", {
        method: "PATCH",
        body: JSON.stringify({
          maintenanceBannerEnabled: maintenanceEnabled,
          maintenanceMessage: maintenanceMessage.trim(),
        }),
      });
      setFeedback("System maintenance settings updated.");
    } catch (err: any) {
      setError(err?.message || "Failed to update system settings");
    }
  };

  return (
    <div className="space-y-6 max-w-2xl">
      {feedback && <SuccessBanner message={feedback} />}
      {error && <ErrorBanner message={error} />}

      <div
        className="rounded-xl border p-4 space-y-2"
        style={{ backgroundColor: "var(--bg-card)", borderColor: "var(--border-color)" }}
      >
        <h3 className="font-semibold text-sm">Administrator Profile & Theme</h3>
        <p className="text-xs" style={{ color: "var(--text-secondary)" }}>
          Email: {user?.email} • Role: {user?.role}
        </p>
        <div className="flex gap-2 pt-2">
          {(["dark", "light"] as const).map((t) => (
            <button
              key={t}
              onClick={() => setTheme(t)}
              className="px-4 py-1.5 rounded-lg text-xs font-semibold border capitalize"
              style={{
                backgroundColor: theme === t ? "var(--primary)" : "var(--bg-secondary)",
                borderColor: "var(--border-color)",
                color: theme === t ? "#00130E" : "var(--text-main)",
              }}
            >
              {t} Mode
            </button>
          ))}
        </div>
      </div>

      {canManageSystem && (
        <form
          onSubmit={handleSystemSettingsSave}
          className="rounded-xl border p-4 space-y-3"
          style={{ backgroundColor: "var(--bg-card)", borderColor: "var(--border-color)" }}
        >
          <h3 className="font-semibold text-sm">System Maintenance Banner</h3>
          <label className="flex items-center gap-2 text-xs cursor-pointer">
            <input
              type="checkbox"
              checked={maintenanceEnabled}
              onChange={(e) => setMaintenanceEnabled(e.target.checked)}
            />
            <span>Enable global maintenance banner</span>
          </label>
          <input
            type="text"
            maxLength={500}
            value={maintenanceMessage}
            onChange={(e) => setMaintenanceMessage(e.target.value)}
            placeholder="Optional maintenance notice..."
            className="w-full px-3 py-2 rounded-xl border text-sm"
            style={{ backgroundColor: "var(--bg-secondary)", borderColor: "var(--border-color)", color: "var(--text-main)" }}
          />
          <button
            type="submit"
            className="px-4 py-2 rounded-xl text-sm font-semibold"
            style={{ backgroundColor: "var(--primary)", color: "#00130E" }}
          >
            Save System Settings
          </button>
        </form>
      )}

      <form
        onSubmit={handleEmailChange}
        className="rounded-xl border p-4 space-y-3"
        style={{ backgroundColor: "var(--bg-card)", borderColor: "var(--border-color)" }}
      >
        <h3 className="font-semibold text-sm">Change Login Email</h3>
        <input
          type="email"
          required
          value={newEmail}
          onChange={(e) => setNewEmail(e.target.value)}
          placeholder="New email address"
          className="w-full px-3 py-2 rounded-xl border text-sm"
          style={{ backgroundColor: "var(--bg-secondary)", borderColor: "var(--border-color)", color: "var(--text-main)" }}
        />
        <input
          type="password"
          required
          value={emailPassword}
          onChange={(e) => setEmailPassword(e.target.value)}
          placeholder="Current password to confirm"
          className="w-full px-3 py-2 rounded-xl border text-sm"
          style={{ backgroundColor: "var(--bg-secondary)", borderColor: "var(--border-color)", color: "var(--text-main)" }}
        />
        <button
          type="submit"
          className="px-4 py-2 rounded-xl text-sm font-semibold"
          style={{ backgroundColor: "var(--primary)", color: "#00130E" }}
        >
          Update Email
        </button>
      </form>

      <form
        onSubmit={handlePasswordChange}
        className="rounded-xl border p-4 space-y-3"
        style={{ backgroundColor: "var(--bg-card)", borderColor: "var(--border-color)" }}
      >
        <h3 className="font-semibold text-sm">Change Password</h3>
        <input
          type="password"
          required
          value={currentPassword}
          onChange={(e) => setCurrentPassword(e.target.value)}
          placeholder="Current password"
          className="w-full px-3 py-2 rounded-xl border text-sm"
          style={{ backgroundColor: "var(--bg-secondary)", borderColor: "var(--border-color)", color: "var(--text-main)" }}
        />
        <input
          type="password"
          required
          minLength={8}
          value={newPassword}
          onChange={(e) => setNewPassword(e.target.value)}
          placeholder="New password (min 8 chars)"
          className="w-full px-3 py-2 rounded-xl border text-sm"
          style={{ backgroundColor: "var(--bg-secondary)", borderColor: "var(--border-color)", color: "var(--text-main)" }}
        />
        <button
          type="submit"
          className="px-4 py-2 rounded-xl text-sm font-semibold"
          style={{ backgroundColor: "var(--primary)", color: "#00130E" }}
        >
          Update Password
        </button>
      </form>
    </div>
  );
};
