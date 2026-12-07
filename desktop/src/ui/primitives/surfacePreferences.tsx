export function AuroraBackdrop() {
  return <div className="aurora-backdrop" data-glisse-backdrop aria-hidden="true" />;
}

export function setSurfaceTransparency(root: HTMLElement, reduced: boolean) {
  if (reduced) root.setAttribute("data-glisse-refraction", "off");
  else root.removeAttribute("data-glisse-refraction");
}
