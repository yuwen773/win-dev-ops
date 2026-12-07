import type { ReactNode } from "react";
import { Button, GlassSurface } from "../ui/primitives";
import type { SpecialistDraft } from "../execution-drawer/ExecutionDrawer";
import { useI18n } from "../i18n/useI18n";

/**
 * V2 Command Bus boundary: any mounted agent extension can ONLY request
 * a structured plan preview routed through ops_runner + ExecutionDrawer.
 * Direct execution or bypassing the approval drawer is structurally impossible.
 */
export interface AgentCommandBus {
  requestPreview: (draft: SpecialistDraft) => void;
}

export interface AgentExtension {
  id: string;
  title: string;
  render: (bus: AgentCommandBus) => ReactNode;
}

export interface AgentSlotProps {
  open: boolean;
  onClose: () => void;
  bus: AgentCommandBus;
  extension?: AgentExtension | null;
}

export function AgentSlot({ open, onClose, bus, extension }: AgentSlotProps) {
  const { t } = useI18n();
  if (!open) return null;

  return (
    <aside
      aria-label={t("agentSlot.title")}
      className="h-full w-80 shrink-0 border-l border-current/10 p-3"
    >
      <GlassSurface variant="regular" className="wdo-card flex h-full flex-col gap-3 p-4">
        <div className="flex items-center justify-between gap-2">
          <h2 className="text-sm font-semibold">{extension?.title ?? t("agentSlot.title")}</h2>
          <Button size="sm" onClick={onClose}>
            {t("common.close")}
          </Button>
        </div>
        {extension ? (
          <div className="min-h-0 flex-1 overflow-y-auto">{extension.render(bus)}</div>
        ) : (
          <p className="text-xs text-[var(--lg-muted)]">{t("agentSlot.description")}</p>
        )}
      </GlassSurface>
    </aside>
  );
}
