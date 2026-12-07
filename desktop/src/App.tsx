import { PreferencesProvider } from "./shell/PreferencesContext";
import { AppShell } from "./shell/AppShell";

export function App() {
  return (
    <PreferencesProvider>
      <AppShell />
    </PreferencesProvider>
  );
}
