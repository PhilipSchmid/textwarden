const tabList = document.querySelector("#examples");
const panels = Array.from(document.querySelectorAll(".gallery figure"));
const tabs = panels.map((panel, index) => {
  const tab = document.createElement("button");
  tab.type = "button";
  tab.id = "tab-" + panel.id;
  tab.textContent = panel.dataset.tab;
  tab.setAttribute("role", "tab");
  tab.setAttribute("aria-controls", panel.id);
  panel.setAttribute("role", "tabpanel");
  panel.setAttribute("aria-labelledby", tab.id);
  tab.addEventListener("click", () => selectExample(index));
  tabList.append(tab);
  return tab;
});

function selectExample(index) {
  panels.forEach((panel, position) => {
    const active = index === position;
    panel.hidden = !active;
    panel.classList.toggle("active", active);
    tabs[position].tabIndex = active ? 0 : -1;
    tabs[position].setAttribute("aria-selected", String(active));
  });
}

function showLinkedSection() {
  const target = document.getElementById(location.hash.slice(1));
  if (target?.matches(".control-list details") && !target.open) {
    target.open = true;
    // Expanding the instructions can move their heading in the grid.
    target.scrollIntoView();
  }
  const linked = panels.indexOf(target?.closest(".gallery figure"));
  if (linked !== -1 && panels[linked].hidden) {
    // The browser cannot scroll to a fragment inside a hidden tab.
    selectExample(linked);
    tabList.scrollIntoView();
  }
}
tabList.setAttribute("role", "tablist");
selectExample(0);
showLinkedSection();
window.addEventListener("hashchange", showLinkedSection);
// Following the same link again after closing a question won't fire hashchange.
document.querySelectorAll('a[href^="#"]').forEach(link => {
  link.addEventListener("click", event => {
    if (event.ctrlKey || event.metaKey || event.shiftKey || event.altKey) return;
    if (link.hash === location.hash) showLinkedSection();
  });
});

const viewer = document.querySelector(".viewer");
const viewerImage = viewer.querySelector(".viewer-image");
const zoom = viewer.querySelector(".viewer-zoom");
if (typeof viewer.showModal === "function") {
  document.querySelectorAll(".capture").forEach(link => {
    link.addEventListener("click", event => {
      if (event.ctrlKey || event.metaKey || event.shiftKey || event.altKey) return;
      event.preventDefault();
      const image = viewerImage.querySelector("img");
      const thumbnail = link.querySelector("img");
      image.src = thumbnail.closest("picture") ? thumbnail.currentSrc : link.href;
      image.alt = thumbnail.alt;
      viewer.querySelector("h3").textContent = Array.from(link.querySelectorAll(".capture-bar span"), label => label.textContent).join(" · ");
      viewerImage.classList.remove("actual-size");
      viewerImage.tabIndex = -1;
      zoom.setAttribute("aria-pressed", "false");
      viewer.showModal();
    });
  });
  zoom.addEventListener("click", () => {
    const enlarged = viewerImage.classList.toggle("actual-size");
    zoom.setAttribute("aria-pressed", String(enlarged));
    viewerImage.tabIndex = enlarged ? 0 : -1;
  });
  viewer.querySelector(".viewer-close").addEventListener("click", () => viewer.close());
  viewer.addEventListener("click", event => {
    if (event.target === viewer) viewer.close();
  });
}

const hero = document.querySelector(".hero");
const ribbon = hero.querySelector(".ink-ribbon");
const trackPointer = matchMedia("(hover: hover) and (pointer: fine) and (prefers-reduced-motion: no-preference)");
hero.addEventListener("pointermove", event => {
  if (!trackPointer.matches) return;
  const bounds = hero.getBoundingClientRect();
  ribbon.style.setProperty("--ribbon-x", ((event.clientX - bounds.left) / bounds.width - .5) * 38 + "px");
  ribbon.style.setProperty("--ribbon-y", ((event.clientY - bounds.top) / bounds.height - .5) * 26 + "px");
});
hero.addEventListener("pointerleave", () => {
  ribbon.style.removeProperty("--ribbon-x");
  ribbon.style.removeProperty("--ribbon-y");
});

tabList.addEventListener("keydown", event => {
  const current = tabs.indexOf(event.target);
  if (current === -1) return;
  const positions = {
    ArrowLeft: (current + tabs.length - 1) % tabs.length,
    ArrowRight: (current + 1) % tabs.length,
    Home: 0,
    End: tabs.length - 1
  };
  if (!Object.hasOwn(positions, event.key)) return;
  event.preventDefault();
  const next = positions[event.key];
  selectExample(next);
  tabs[next].focus();
});

if ("IntersectionObserver" in window && matchMedia("(prefers-reduced-motion: no-preference)").matches) {
  const observer = new IntersectionObserver(entries => {
    for (const entry of entries) entry.target.classList.toggle("outside", !entry.isIntersecting);
  });
  document.documentElement.classList.add("motion");
  document.querySelectorAll(".reveal").forEach(element => observer.observe(element));
}
