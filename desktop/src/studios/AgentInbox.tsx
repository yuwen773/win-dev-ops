import { useState } from "react";
import { engine, type InboxRequest } from "../engine/client";
import { useI18n } from "../i18n/useI18n";
import { Button, GlassSurface } from "../ui/primitives";

interface InboxProps {
  requests: InboxRequest[];
  problem: string | null;
  refresh: () => Promise<void>;
  open: (request: InboxRequest) => void;
  openRun: (runId: string) => void;
}

export function AgentInbox({ requests, problem, refresh, open, openRun }: InboxProps) {
  const { t, language } = useI18n();
  const [dismissing, setDismissing] = useState<string | null>(null);
  const [actionError, setActionError] = useState<string | null>(null);
  const dates = new Intl.DateTimeFormat(language, { dateStyle: "medium", timeStyle: "short" });
  const formatTime = (value: string) => {
    const parsed = new Date(value);
    return Number.isFinite(parsed.getTime()) ? dates.format(parsed) : value;
  };

  const dismiss = async (request: InboxRequest) => {
    setDismissing(request.request_id);
    setActionError(null);
    try {
      await engine.rejectInbox(request.request_id);
      await refresh();
    } catch (error) {
      setActionError(String(error));
    } finally {
      setDismissing(null);
    }
  };

  return (
    <section className="mx-auto flex w-full max-w-[1440px] flex-col gap-5 px-6 py-6 lg:px-8">
      <div className="flex items-center justify-between gap-3">
        <h1 className="text-lg font-semibold">{t("nav.inbox")}</h1>
        <Button size="sm" onClick={() => void refresh()}>{t("history.refresh")}</Button>
      </div>
      {(problem || actionError) && <p role="alert" className="break-words text-sm">{problem ?? actionError}</p>}
      {!problem && requests.length === 0 && <p className="text-sm">{t("inbox.empty")}</p>}
      {requests.map(request => (
        <GlassSurface key={request.request_id} variant="regular" className="wdo-card flex flex-col gap-2 p-4">
          <h2 className="break-words text-sm font-semibold">{request.title}</h2>
          <p className="break-words text-xs text-[var(--lg-muted)]">{t("inbox.source", { name: request.submitted_by, time: formatTime(request.submitted_at) })}</p>
          <p className="whitespace-pre-wrap break-words text-sm">{request.reason}</p>
          {request.approval_started ? (
            <div className="flex flex-wrap items-center gap-2">
              <p className="text-xs">{t("inbox.claimed")}</p>
              {request.approved_preview_id && (
                <Button size="sm" onClick={() => openRun(request.approved_preview_id!)}>{t("history.details")}</Button>
              )}
            </div>
          ) : (
            <div className="flex flex-wrap gap-2">
              <Button size="sm" onClick={() => open(request)} disabled={dismissing !== null}>{t("storage.preview")}</Button>
              <Button size="sm" onClick={() => void dismiss(request)} disabled={dismissing !== null}>{t("inbox.dismiss")}</Button>
            </div>
          )}
        </GlassSurface>
      ))}
    </section>
  );
}
