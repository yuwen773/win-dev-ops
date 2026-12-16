import { useCallback, useEffect, useRef, useState } from "react";
import { parseTriage } from "../contracts/parse";
import type { TriageReport } from "../contracts/types";
import { engine } from "../engine/client";

export interface HistoryEntry {
  recordedAt: string;
  engineVersion: string;
  report: TriageReport;
}

export function useTriage() {
  const [report, setReport] = useState<TriageReport | null>(null);
  const [history, setHistory] = useState<HistoryEntry[]>([]);
  const [historyProblem, setHistoryProblem] = useState<string | null>(null);
  const [running, setRunning] = useState(false);
  const [problem, setProblem] = useState<{ message: string; unsupported: boolean } | null>(null);
  const historyRequest = useRef(0);
  const runningRef = useRef(false);

  const refreshHistory = useCallback(async () => {
    const request = ++historyRequest.current;
    try {
      const records = await engine.listTriageHistory();
      if (request !== historyRequest.current) return;
      setHistory(records.flatMap((record) => {
        const parsed = parseTriage(record.report);
        return parsed.ok ? [{ recordedAt: record.recorded_at, engineVersion: record.engine_version, report: parsed.value }] : [];
      }));
      setHistoryProblem(null);
    } catch (cause) {
      if (request === historyRequest.current) setHistoryProblem(String(cause));
    }
  }, []);

  useEffect(() => {
    void refreshHistory();
    return () => { historyRequest.current++; };
  }, [refreshHistory]);

  const run = useCallback(async () => {
    if (runningRef.current) return;
    runningRef.current = true;
    setRunning(true);
    setProblem(null);
    try {
      const outcome = await engine.runTriage();
      if (outcome.contract_error) {
        setProblem({ message: outcome.contract_error, unsupported: false });
        return;
      }
      if (outcome.document === null) {
        setProblem({ message: outcome.message ?? `exit ${outcome.exit_code}`, unsupported: false });
        return;
      }
      const parsed = parseTriage(outcome.document);
      if (!parsed.ok) {
        setProblem({ message: parsed.message, unsupported: parsed.kind === "unsupported_version" });
        return;
      }
      if (outcome.exit_code !== 0) {
        setProblem({ message: outcome.message ?? `exit ${outcome.exit_code}`, unsupported: false });
        return;
      }
      setReport(parsed.value);
      if (outcome.history_error) setHistoryProblem(outcome.history_error);
      else await refreshHistory();
    } catch (cause) {
      setProblem({ message: String(cause), unsupported: false });
    } finally {
      runningRef.current = false;
      setRunning(false);
    }
  }, [refreshHistory]);

  return { report: report ?? history[0]?.report ?? null, history, historyProblem, running, problem, run };
}
