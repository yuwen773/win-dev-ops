import { fireEvent, render, screen } from "@testing-library/react";
import { expect, it, vi } from "vitest";
import { PreferencesProvider } from "../shell/PreferencesContext";
import { DirectorySizes } from "./DirectorySizes";

const scanDirectory = vi.hoisted(() => vi.fn());
vi.mock("../engine/client", () => ({ scanDirectory, cancelDirectoryScan: vi.fn() }));
vi.mock("../ui/primitives", () => ({
  GlassSurface: ({ children }: { children: React.ReactNode }) => <div>{children}</div>,
  Button: ({ children, onClick, disabled }: React.ComponentProps<"button">) => <button onClick={onClick} disabled={disabled}>{children}</button>,
  Input: ({ onValueChange, ...props }: React.ComponentProps<"input"> & { onValueChange(value: string): void }) =>
    <input {...props} onChange={event => onValueChange(event.currentTarget.value)} />,
}));

it("reports an inaccessible directory without presenting an aggregate and allows a retry", async () => {
  localStorage.setItem("win-dev-ops.desktop.preferences", JSON.stringify({ language: "en-US" }));
  scanDirectory.mockRejectedValueOnce("Access denied").mockResolvedValueOnce(false);
  render(<PreferencesProvider><DirectorySizes drives={[]} /></PreferencesProvider>);

  fireEvent.change(screen.getByLabelText("Directory path"), { target: { value: "C:\\protected" } });
  fireEvent.click(screen.getByRole("button", { name: "Scan directory" }));
  expect((await screen.findByRole("alert")).textContent).toContain("Access denied");
  expect(screen.queryByText(/Measured .* across/)).toBeNull();

  fireEvent.click(screen.getByRole("button", { name: "Scan directory" }));
  expect(await screen.findByText(/Scan cancelled/)).toBeTruthy();
  expect(scanDirectory).toHaveBeenCalledTimes(2);
});
