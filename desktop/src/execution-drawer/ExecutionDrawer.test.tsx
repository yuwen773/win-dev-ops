import { fireEvent, render, screen, waitFor } from "@testing-library/react";
import { beforeEach, describe, expect, it, vi } from "vitest";
import { PreferencesProvider } from "../shell/PreferencesContext";
import { ExecutionDrawer } from "./ExecutionDrawer";
import { engine } from "../engine/client";
import { readFixture } from "../test/fixtures";

vi.mock("../engine/client", () => ({
  engine: {
    checkEnvironment: vi.fn(),
    runTriage: vi.fn(),
    runStorageAudit: vi.fn(),
    createPlanDraft: vi.fn(),
    previewPlan: vi.fn(),
    executePlan: vi.fn(),
    queryRun: vi.fn(),
    undoRun: vi.fn(),
    quarantineAction: vi.fn(),
  },
  subscribeSteps: vi.fn(async () => () => {}),
}));

vi.mock("../ui/primitives", async () => {
  const React = await import("react");
  type Props = { children?: React.ReactNode } & Record<string, unknown>;
  const box = (tag: string) =>
    function Box({ children, className }: Props) {
      return React.createElement(tag, { className }, children);
    };
  return {
    Button: ({ children, onClick, disabled }: Props) =>
      React.createElement(
        "button",
        { type: "button", onClick: onClick as (() => void) | undefined, disabled: Boolean(disabled) },
        children,
      ),
    Checkbox: ({ checked, onCheckedChange }: Props) =>
      React.createElement("input", {
        type: "checkbox",
        checked: Boolean(checked),
        onChange: (event: React.ChangeEvent<HTMLInputElement>) =>
          (onCheckedChange as ((value: boolean) => void) | undefined)?.(event.target.checked),
      }),
    GlassSurface: box("div"),
    Modal: box("div"),
    ModalBody: box("div"),
    ModalClose: box("button"),
    ModalFooter: box("div"),
    ModalHeader: box("div"),
    ModalTitle: box("h2"),
    Progress: box("div"),
    Spinner: box("span"),
  };
});

const PREVIEW_ID = "0123456789abcdef0123456789abcdef";
const PLAN_SHA = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa";

function fixture(name: string): Record<string, unknown> {
  return readFixture(name);
}

function renderDrawer() {
  return render(
    <PreferencesProvider>
      <ExecutionDrawer open onOpenChange={() => {}} draftPath="C:\\draft.json" />
    </PreferencesProvider>,
  );
}

function executeButton(): HTMLButtonElement {
  return screen.getByRole("button", { name: "Approve and execute" }) as HTMLButtonElement;
}

beforeEach(() => {
  localStorage.setItem(
    "win-dev-ops.desktop.preferences",
    JSON.stringify({ theme: "dark", language: "en-US", reduceTransparency: false }),
  );
  vi.mocked(engine.previewPlan).mockReset();
  vi.mocked(engine.executePlan).mockReset();
  vi.mocked(engine.queryRun).mockReset();
  vi.mocked(engine.undoRun).mockReset();
  vi.mocked(engine.quarantineAction).mockReset();
});

describe("ExecutionDrawer", () => {
  it("shows a run with missing liveness evidence as needing verification", async () => {
    vi.mocked(engine.queryRun).mockResolvedValue({ exit_code: 0, message: null, document: {
      ...fixture("run-uac-cancelled-after-user"), status: "RUNNING", observation: "NEEDS_VERIFICATION",
      reason_code: "RUN_STATE_UNVERIFIED", rollback: { availability: "full" },
    } });
    render(<PreferencesProvider><ExecutionDrawer open onOpenChange={vi.fn()} draftPath={null} recordedRun={PREVIEW_ID} /></PreferencesProvider>);
    expect(await screen.findByText(/Run status: Needs verification/)).toBeTruthy();
    expect(screen.queryByRole("button", { name: "Undo this run" })).toBeNull();
  });
  it("confirms permanent purge in the drawer and invalidates the storage audit", async () => {
    const onMutation = vi.fn();
    vi.mocked(engine.quarantineAction).mockResolvedValue({
      exit_code: 0,
      document: { ...fixture("run-uac-cancelled-after-user"), last_quarantine_action: { status: "SUCCEEDED", measured_free_bytes_delta: 4096 } },
      message: null,
    });
    render(<PreferencesProvider><ExecutionDrawer open draftPath={null} onOpenChange={vi.fn()}
      onMutation={onMutation} quarantineAction={{ runId: PREVIEW_ID, kind: "Purge", item: {
        id: "sample", step_id: "1", size_bytes: 4096, state: "held", eligible_for_purge_at: "2026-12-01T00:00:00Z",
        original_path: "C:\\cache", quarantine_path: "C:\\held", sha256: PLAN_SHA,
      } }} /></PreferencesProvider>);
    expect(engine.quarantineAction).not.toHaveBeenCalled();
    fireEvent.click(screen.getByRole("button", { name: "Permanently purge" }));
    await waitFor(() => expect(onMutation).toHaveBeenCalledWith("storage"));
    expect(engine.quarantineAction).toHaveBeenCalledWith(PREVIEW_ID, "sample", "Purge", true);
  });

  it("previews, executes and undoes a run", async () => {
    vi.mocked(engine.previewPlan).mockResolvedValue({
      exit_code: 0,
      document: fixture("preview-success"),
      message: null,
    });
    vi.mocked(engine.executePlan).mockResolvedValue({
      exit_code: 0,
      document: fixture("run-uac-cancelled-after-user"),
      message: null,
    });
    vi.mocked(engine.undoRun).mockResolvedValue({
      exit_code: 0,
      document: {
        ...fixture("run-uac-cancelled-after-user"),
        undo_status: "SUCCEEDED",
        rollback: { availability: "none" },
      },
      message: null,
    });

    renderDrawer();
    expect((await screen.findAllByText("C:\\Users\\Example\\Documents\\sample.txt")).length).toBeGreaterThan(0);
    expect(executeButton().disabled).toBe(false);

    fireEvent.click(executeButton());
    await waitFor(() => expect(engine.executePlan).toHaveBeenCalledWith(PREVIEW_ID, PLAN_SHA, false));
    expect(await screen.findByText(/Run status: PARTIAL/)).toBeTruthy();

    fireEvent.click(screen.getByRole("button", { name: "Undo this run" }));
    await waitFor(() => expect(engine.undoRun).toHaveBeenCalledWith(PREVIEW_ID));
    expect(await screen.findByText(/Undo status: SUCCEEDED/)).toBeTruthy();
  });

  it("keeps a blocked preview from executing", async () => {
    vi.mocked(engine.previewPlan).mockResolvedValue({
      exit_code: 2,
      document: fixture("preview-rejected"),
      message: null,
    });

    renderDrawer();
    expect(await screen.findByText(/Reason: PREFLIGHT_BLOCKED/)).toBeTruthy();
    expect(executeButton().disabled).toBe(true);
  });

  it("requires a separate permanent deletion confirmation", async () => {
    const base = fixture("preview-success") as { actions: Record<string, unknown>[] };
    const preview = {
      ...base,
      actions: [
        {
          ...base.actions[0],
          requires_permanent_confirmation: true,
          risk: "permanent",
          reversible: false,
          after: { state: "deleted" },
        },
      ],
    };
    vi.mocked(engine.previewPlan).mockResolvedValue({ exit_code: 0, document: preview, message: null });
    vi.mocked(engine.executePlan).mockResolvedValue({
      exit_code: 0,
      document: fixture("run-uac-cancelled-after-user"),
      message: null,
    });

    renderDrawer();
    const blocked = (await screen.findByRole("button", { name: "Approve and execute" })) as HTMLButtonElement;
    expect(blocked.disabled).toBe(true);
    fireEvent.click(screen.getByRole("checkbox"));
    await waitFor(() => expect(executeButton().disabled).toBe(false));
    fireEvent.click(executeButton());
    await waitFor(() => expect(engine.executePlan).toHaveBeenCalledWith(PREVIEW_ID, PLAN_SHA, true));
  });

  it("refuses unknown preview versions and keeps unknown manifests view-only", async () => {
    vi.mocked(engine.previewPlan).mockResolvedValue({
      exit_code: 2,
      document: { ...fixture("preview-success"), schema_version: 99 },
      message: null,
    });
    const first = renderDrawer();
    expect(await screen.findByText(/Result version is not supported/)).toBeTruthy();
    expect(screen.queryByRole("button", { name: "Approve and execute" })).toBeNull();
    first.unmount();

    vi.mocked(engine.previewPlan).mockResolvedValue({
      exit_code: 0,
      document: fixture("preview-success"),
      message: null,
    });
    vi.mocked(engine.executePlan).mockResolvedValue({
      exit_code: 0,
      document: fixture("run-unknown-version"),
      message: null,
    });
    renderDrawer();
    fireEvent.click(await screen.findByRole("button", { name: "Approve and execute" }));
    expect(await screen.findByText(/view only/)).toBeTruthy();
    expect(screen.queryByRole("button", { name: "Undo this run" })).toBeNull();
  });
});
