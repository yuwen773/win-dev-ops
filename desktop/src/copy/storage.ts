import type { Language } from "../i18n/dict";

export interface FindingCopy {
  title: string;
  explanation: string;
  risk: string;
  reversibility: string;
}

type CopyEntry = Record<Language, FindingCopy>;

const fallback: CopyEntry = {
  "zh-CN": {
    title: "未归类的存储发现项",
    explanation: "引擎报告了这一项，但当前版本没有对应的人类文案。",
    risk: "请以引擎给出的严重程度与参数为准。",
    reversibility: "未知。",
  },
  "en-US": {
    title: "Unclassified storage finding",
    explanation: "The engine reported this finding, but this version has no human copy for it.",
    risk: "Rely on the severity and parameters the engine reported.",
    reversibility: "Unknown.",
  },
};

export const storageFindingCopy: Record<string, CopyEntry> = {
  backflow: {
    "zh-CN": {
      title: "缓存回流到 C 盘",
      explanation: "环境变量已把缓存指向其他盘，但默认的 C 盘路径又重新长出了缓存。",
      risk: "C 盘空间会持续被占用，且清理后可能再次生成。",
      reversibility: "通过原生配置兜底或迁移目录处理，配置变更可回滚。",
    },
    "en-US": {
      title: "Cache backflow onto C:",
      explanation: "An environment variable already points the cache elsewhere, yet the default C: path grew again.",
      risk: "C: keeps filling up, and cleanup alone may not stop it from returning.",
      reversibility: "Handled through a native config backstop or relocation; the config change is reversible.",
    },
  },
  unredirected: {
    "zh-CN": {
      title: "未重定向的开发缓存",
      explanation: "该缓存仍在 C 盘默认位置，且没有环境变量把它指向别处。",
      risk: "占用 C 盘空间；迁移前需要确认工具仍能正常工作。",
      reversibility: "迁移目录并设置环境变量后可回滚到原路径。",
    },
    "en-US": {
      title: "Unredirected dev cache",
      explanation: "The cache still sits at its default C: location with no environment variable pointing elsewhere.",
      risk: "It consumes C: space; confirm the tool still works before relocating.",
      reversibility: "Relocation plus an environment variable can be rolled back to the original path.",
    },
  },
  app_cache: {
    "zh-CN": {
      title: "应用缓存占用",
      explanation: "应用自身的缓存目录体积较大。",
      risk: "删除缓存通常安全，但可能触发首次重新下载或重新索引。",
      reversibility: "缓存可重新生成；删除前请确认应用已关闭。",
    },
    "en-US": {
      title: "Application cache usage",
      explanation: "The application's own cache directory is large.",
      risk: "Deleting caches is usually safe, but it may trigger a re-download or re-index.",
      reversibility: "Caches regenerate; close the application before deleting.",
    },
  },
  updater_cache: {
    "zh-CN": {
      title: "更新器缓存",
      explanation: "更新器留下的安装包缓存体积较大。",
      risk: "删除后更新器会重新下载需要的包。",
      reversibility: "缓存可重新下载，不影响已安装的程序。",
    },
    "en-US": {
      title: "Updater cache",
      explanation: "The updater left a large installer cache behind.",
      risk: "After deletion the updater re-downloads what it needs.",
      reversibility: "The cache can be downloaded again; installed programs are unaffected.",
    },
  },
  native_config_missing: {
    "zh-CN": {
      title: "缺少原生配置兜底",
      explanation: "该工具的缓存路径只靠环境变量生效，工具自身的配置文件里没有对应设置。",
      risk: "环境变量丢失或被覆盖时，缓存会回到 C 盘默认位置。",
      reversibility: "写入配置文件属于可回滚的配置变更。",
    },
    "en-US": {
      title: "Missing native config backstop",
      explanation: "The tool's cache path only follows an environment variable; its own config file has no matching setting.",
      risk: "If the variable is lost or overridden, the cache falls back to its default C: path.",
      reversibility: "Writing the config file is a reversible configuration change.",
    },
  },
};

export function describeFinding(type: string, language: Language): FindingCopy {
  return (storageFindingCopy[type] ?? fallback)[language];
}
