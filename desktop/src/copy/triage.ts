import type { TriagePillar, TriageStatus } from "../contracts/types";
import type { Language } from "../i18n/dict";
import type { View } from "../shell/AppShell";
import type { TriageDetails } from "../studios/triageDetails";

export interface PillarHumanSummary {
  view: View;
  displayName: string;
  headline: string;
  chips: string[];
}

export function pillarToView(pillar: string): View {
  switch (pillar) {
    case "Storage": return "storage";
    case "Network": return "network";
    case "Apps": return "apps";
    case "Performance": return "performance";
    case "Environment": return "environment";
    default: return "triage";
  }
}

export function statusBadgeClass(status: TriageStatus): string {
  switch (status) {
    case "GREEN": return "wdo-badge-green";
    case "YELLOW": return "wdo-badge-yellow";
    case "RED": return "wdo-badge-red";
    default: return "wdo-badge-unknown";
  }
}

export function formatFriendlyTime(iso: string, language: Language): string {
  const date = new Date(iso);
  if (!Number.isFinite(date.valueOf())) return iso;
  return new Intl.DateTimeFormat(language, {
    year: "numeric",
    month: "short",
    day: "numeric",
    hour: "2-digit",
    minute: "2-digit",
  }).format(date);
}

export function summarizePillar(
  pillar: TriagePillar,
  details: TriageDetails,
  language: Language,
): PillarHumanSummary {
  const zh = language === "zh-CN";
  const view = pillarToView(pillar.pillar);

  if (pillar.pillar === "Storage") {
    const chips: string[] = [];
    for (const d of details.disks.slice(0, 2)) {
      if (d.freeGb !== null) {
        chips.push(zh ? `${d.drive} 可用 ${d.freeGb} GB` : `${d.drive} ${d.freeGb} GB free`);
      }
    }
    if (details.pagefileGb !== null) {
      chips.push(zh ? `页面文件 ${details.pagefileGb} GB` : `Pagefile ${details.pagefileGb} GB`);
    }
    let headline = pillar.status === "GREEN" || details.pagefileBloated
      ? (pillar.reason ?? pillar.summary)
      : (zh ? "存储检查发现需关注的信号，建议进入存储工作台查看详情" : "Storage check found signals worth review; open the Storage studio");
    if (details.pagefileBloated && details.pagefileGb !== null) {
      headline = zh
        ? `系统页面文件膨胀至 ${details.pagefileGb} GB，建议进入工作台限幅`
        : `System pagefile bloated to ${details.pagefileGb} GB; cap recommended`;
    } else if (pillar.status === "GREEN") {
      headline = zh ? "各磁盘剩余空间充足，存储结构健康" : "Disk free space and storage layout look healthy";
    }
    return { view, displayName: zh ? "存储与磁盘" : "Storage", headline, chips };
  }

  if (pillar.pillar === "Network") {
    const chips: string[] = [];
    const tunCount = details.tunAdapters.length;
    chips.push(zh ? `TUN 代理 ${tunCount > 0 ? "开启" : "关闭"}` : `TUN ${tunCount > 0 ? "ON" : "OFF"}`);
    if (/WinINET=OFF/i.test(pillar.summary)) {
      chips.push(zh ? "WinINET 关闭" : "WinINET OFF");
    } else if (/WinINET=ON/i.test(pillar.summary)) {
      chips.push(zh ? "WinINET 开启" : "WinINET ON");
    }
    if (/WinHTTP=Direct/i.test(pillar.summary)) {
      chips.push(zh ? "WinHTTP 直连" : "WinHTTP Direct");
    }
    const headline =
      pillar.status === "GREEN"
        ? (zh ? "代理平面无冲突，网络路由与 DNS 状态正常" : "No proxy plane conflicts; routing and DNS look healthy")
        : (pillar.reason ?? (zh ? "检测到代理平面重叠或网络异常，建议进入矩阵排查" : "Proxy overlap or network anomaly detected"));
    return { view, displayName: zh ? "网络与代理" : "Network", headline, chips };
  }

  if (pillar.pillar === "Apps") {
    const scattered = details.scatteredRoots.length;
    const chips = [
      scattered === 0
        ? (zh ? "根目录散装 0 项" : "0 scattered roots")
        : (zh ? `疑似散装目录 ${scattered} 处` : scattered === 1 ? "1 scattered root" : `${scattered} scattered roots`),
    ];
    const headline =
      pillar.status === "GREEN"
        ? (zh ? "数据盘根目录整洁，可随时拖入应用安全装箱" : "Drive roots are clean; drop any folder to box safely")
        : (zh ? `检测到 ${scattered} 处根目录散装文件，建议使用 App Boxer 归拢` : `${scattered} flat-installed root(s) found; boxing recommended`);
    return { view, displayName: zh ? "应用归拢" : "Apps", headline, chips };
  }

  if (pillar.pillar === "Performance") {
    const chips: string[] = [];
    if (details.memory.usedPct !== null) {
      chips.push(zh ? `内存 ${details.memory.usedPct}%` : `RAM ${details.memory.usedPct}%`);
    }
    if (details.memory.availGb !== null) {
      chips.push(zh ? `可用 ${details.memory.availGb} GB` : `${details.memory.availGb} GB avail`);
    }
    if (details.memory.nonpagedGb !== null) {
      chips.push(zh ? `非分页池 ${details.memory.nonpagedGb} GB` : `NonPaged ${details.memory.nonpagedGb} GB`);
    }
    let headline = pillar.status === "GREEN"
      ? (pillar.reason ?? pillar.summary)
      : (zh ? "性能检查发现需关注的信号，建议进入性能工作台查看详情" : "Performance check found signals worth review; open the Performance studio");
    if (pillar.status === "GREEN") {
      headline = zh ? "内存压力、内核池与电源方案均在健康范围" : "Memory, kernel pool, and power overlay are healthy";
    } else if (details.memory.usedPct !== null && details.memory.usedPct >= 85) {
      headline = zh
        ? `物理内存占用偏高（${details.memory.usedPct}%），建议检查高内存进程与驱动 Tag`
        : `High physical memory pressure (${details.memory.usedPct}%); inspect top processes and pool tags`;
    } else if (details.memory.nonpagedGb !== null && details.memory.nonpagedGb >= 1.2) {
      headline = zh
        ? `内核非分页池偏高（${details.memory.nonpagedGb} GB），建议查看驱动 Tag 榜`
        : `Elevated kernel Non-Paged Pool (${details.memory.nonpagedGb} GB); check driver tags`;
    }
    return { view, displayName: zh ? "性能与功耗" : "Performance", headline, chips };
  }

  if (pillar.pillar === "Environment") {
    const p0 = Number(details.env.findings_p0 ?? 0);
    const p1 = Number(details.env.findings_p1 ?? 0);
    const p2 = Number(details.env.findings_p2 ?? 0);
    const mShadow = Number(details.env.machine_shadows_user_count ?? 0);
    const stubs = Number(details.env.store_stub_total_count ?? 0);
    const chips: string[] = [];
    if (mShadow > 0) chips.push(zh ? `PATH 覆盖 ${mShadow} 项` : `PATH shadow: ${mShadow}`);
    chips.push(zh ? `Store 空壳 ${stubs}` : `Store stubs: ${stubs}`);
    if (p0 + p1 + p2 > 0) chips.push(`P0:${p0} · P1:${p1} · P2:${p2}`);

    const headline =
      pillar.status === "GREEN"
        ? (zh ? "PATH 拓扑、工具链与 UTF-8 编码配置健康" : "PATH topology, toolchains, and UTF-8 switches look healthy")
        : (zh
            ? `发现 ${p0 + p1} 项重要环境问题${mShadow > 0 ? "（含 Machine 覆盖 User PATH）" : ""}，建议排查`
            : `Found ${p0 + p1} important env ${p0 + p1 === 1 ? "issue" : "issues"}${mShadow > 0 ? " (including PATH shadowing)" : ""}`);
    return { view, displayName: zh ? "开发环境" : "Environment", headline, chips };
  }

  const fallbackHeadline = pillar.status === "GREEN"
    ? (zh ? "该维度整体健康" : "This pillar looks healthy")
    : (zh ? "该维度需关注，建议进入对应工作台查看详情" : "This pillar needs attention; open its studio for details");
  return { view, displayName: pillar.pillar, headline: fallbackHeadline, chips: [] };
}
