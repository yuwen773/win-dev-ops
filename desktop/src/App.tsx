import { Component, type ReactNode } from "react";
import { PreferencesProvider } from "./shell/PreferencesContext";
import { AppShell } from "./shell/AppShell";

/** Last-resort boundary: a malformed engine document must not white-screen the app. */
class ErrorBoundary extends Component<{ children: ReactNode }, { failed: boolean }> {
  state = { failed: false };
  static getDerivedStateFromError() { return { failed: true }; }
  componentDidCatch(error: unknown) { console.error("render failed", error); }
  render() {
    if (!this.state.failed) return this.props.children;
    return (
      <div role="alert" style={{ padding: "2rem", fontFamily: "system-ui" }}>
        <h1>界面渲染失败 / Interface failed to render</h1>
        <p>请重启应用；若反复出现，请附上日志反馈。Engine documents that do not match the contract are now rejected instead of crashing.</p>
        <button type="button" onClick={() => window.location.reload()}>重启 / Reload</button>
      </div>
    );
  }
}

export function App() {
  return (
    <PreferencesProvider>
      <ErrorBoundary>
        <AppShell />
      </ErrorBoundary>
    </PreferencesProvider>
  );
}
