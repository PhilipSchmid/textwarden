// The source order remains a readable gallery when scripts are disabled.
const carousels = new Map();

function arrow(direction, label, move) {
  const button = document.createElement("button");
  button.type = "button";
  button.className = direction < 0 ? "slide-arrow slide-back" : "slide-arrow slide-next";
  button.setAttribute("aria-label", (direction < 0 ? "Previous" : "Next") + " " + label);
  button.innerHTML = '<svg aria-hidden="true"><use href="#i-arrow"/></svg>';
  button.addEventListener("click", () => move(direction));
  return button;
}

function enableSwipe(root, move) {
  // Let the inner gallery handle its own gestures, leaving vertical scrolling and pinch zoom native.
  let start;
  root.addEventListener("touchstart", event => {
    start = event.touches.length === 1 && event.target.closest("[data-carousel], .viewer-stage") === root &&
      !event.target.closest(".slide-controls, .slide-arrow") ? event.touches[0] : null;
  }, {passive: true});
  root.addEventListener("touchcancel", () => { start = null; });
  root.addEventListener("touchend", event => {
    if (!start) return;
    const dx = event.changedTouches[0].clientX - start.clientX;
    const dy = event.changedTouches[0].clientY - start.clientY;
    start = null;
    if (Math.abs(dx) > Math.max(48, Math.abs(dy) * 1.5)) move(dx < 0 ? 1 : -1);
  }, {passive: true});
}

function createCarousel(root) {
  const controls = root.querySelector(".slide-controls");
  const title = controls.getAttribute("aria-label");
  const panels = Array.from(root.querySelectorAll(":scope > [data-tab], :scope > .capture-variants > [data-tab]"));
  const list = document.createElement("div");
  list.className = "slide-tabs";
  list.setAttribute("role", "tablist");
  list.setAttribute("aria-label", title);
  const status = document.createElement("span");
  status.className = "slide-status";
  status.setAttribute("role", "status");
  let current = 0;
  const tabs = panels.map((panel, index) => {
    const tab = document.createElement("button");
    tab.type = "button";
    tab.id = "tab-" + panel.id;
    tab.textContent = panel.dataset.tab;
    tab.dataset.count = (index + 1) + " / " + panels.length;
    tab.setAttribute("role", "tab");
    tab.setAttribute("aria-controls", panel.id);
    panel.setAttribute("role", "tabpanel");
    panel.setAttribute("aria-labelledby", tab.id);
    tab.addEventListener("click", () => select(index));
    list.append(tab);
    return tab;
  });

  function centerTab() {
    const active = tabs[current].getBoundingClientRect();
    const rail = list.getBoundingClientRect();
    list.scrollLeft += active.left + active.width / 2 - rail.left - rail.width / 2;
  }

  function select(index, focus = false) {
    const next = (index + panels.length) % panels.length;
    root.dataset.direction = index < current ? "back" : "forward";
    current = next;
    panels.forEach((panel, position) => {
      const active = position === next;
      panel.hidden = !active;
      panel.classList.toggle("active", active);
      tabs[position].tabIndex = active ? 0 : -1;
      tabs[position].setAttribute("aria-selected", String(active));
    });
    if (focus) tabs[next].focus({preventScroll: true});
    centerTab();
    status.textContent = panels[next].dataset.tab + ", " + (next + 1) + " of " + panels.length;
  }

  controls.setAttribute("role", "group");
  controls.append(list, status);
  const stage = root.querySelector(":scope > .capture-variants") || root;
  const move = direction => select(current + direction);
  // Nested comparisons use their two tabs and swipe. The outer arrows change features.
  if (!root.parentElement.closest("[data-carousel]")) {
    stage.insertBefore(arrow(-1, "slide in " + title, move), panels[0]);
    stage.append(arrow(1, "slide in " + title, move));
  }
  list.addEventListener("keydown", event => {
    const positions = {ArrowLeft: current - 1, ArrowRight: current + 1, Home: 0, End: panels.length - 1};
    if (!Object.hasOwn(positions, event.key)) return;
    event.preventDefault();
    select(positions[event.key], true);
  });

  enableSwipe(root, move);
  select(0);
  new ResizeObserver(centerTab).observe(list);
  carousels.set(root, {panels, select});
}

document.querySelectorAll("[data-carousel]").forEach(createCarousel);

function revealSlide(target) {
  let changed = false;
  for (const {panels, select} of carousels.values()) {
    const linked = panels.findIndex(panel => panel.contains(target));
    if (linked >= 0 && panels[linked].hidden) {
      select(linked);
      changed = true;
    }
  }
  return changed;
}

function showLinkedSection() {
  const target = document.getElementById(location.hash.slice(1));
  if (!target) return;
  let reveal = false;
  const details = target.closest(".control-list details");
  if (details && !details.open) {
    details.open = true;
    reveal = true;
  }
  if (revealSlide(target) || reveal) (target.closest("[data-carousel]") || target).scrollIntoView();
}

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
if (typeof viewer.showModal === "function") {
  const stage = viewer.querySelector(".viewer-stage");
  const heading = viewer.querySelector("h3");
  const previous = arrow(-1, "screenshot", move);
  const next = arrow(1, "screenshot", move);
  stage.prepend(previous);
  stage.append(next);
  let links = [];
  let current = 0;

  function display(link) {
    // Use the responsive source even when a hidden thumbnail hasn't loaded yet.
    const picture = link.querySelector("picture");
    const content = picture ? picture.cloneNode(true) : new Image();
    const image = picture ? content.querySelector("img") : content;
    image.loading = "eager";
    if (!picture) {
      image.src = link.href;
      image.alt = link.querySelector("img").alt;
    }
    viewerImage.replaceChildren(content);
    heading.textContent = Array.from(link.querySelectorAll(".capture-bar span"), label => label.textContent).join(" · ");
  }

  function move(direction) {
    if (links.length < 2) return;
    current = (current + direction + links.length) % links.length;
    revealSlide(links[current]);
    display(links[current]);
  }

  document.querySelectorAll(".capture").forEach(link => {
    link.addEventListener("click", event => {
      if (event.ctrlKey || event.metaKey || event.shiftKey || event.altKey) return;
      event.preventDefault();
      // The feature gallery includes both screenshots of AI Compose.
      const group = link.closest(".gallery") || link.closest("[data-carousel]");
      links = group ? Array.from(group.querySelectorAll(".capture")) : [link];
      current = links.indexOf(link);
      previous.hidden = next.hidden = links.length < 2;
      display(link);
      viewer.showModal();
    });
  });
  viewer.addEventListener("keydown", event => {
    if (event.altKey || event.metaKey || event.ctrlKey || links.length < 2) return;
    if (event.key !== "ArrowLeft" && event.key !== "ArrowRight") return;
    event.preventDefault();
    move(event.key === "ArrowLeft" ? -1 : 1);
  });
  enableSwipe(stage, move);
  viewer.addEventListener("close", () => {
    // The original opener may now be in a hidden slide.
    links[current]?.focus({preventScroll: true});
  });
  viewer.querySelector(".viewer-close").addEventListener("click", () => viewer.close());
  viewer.addEventListener("click", event => {
    if (event.target === viewer) viewer.close();
  });
}

const copyButton = document.querySelector(".brew-command button");
if (copyButton) {
  const command = document.querySelector(".brew-command code");
  const feedback = document.querySelector(".brew-install [role=status]");
  let reset;
  copyButton.hidden = false;
  copyButton.addEventListener("click", async () => {
    try {
      await navigator.clipboard.writeText(command.textContent);
      copyButton.classList.add("copied");
      feedback.textContent = "Copied!";
    } catch {
      window.getSelection()?.selectAllChildren(command);
      copyButton.classList.remove("copied");
      feedback.textContent = "Copy the selected command manually.";
    }
    clearTimeout(reset);
    reset = setTimeout(() => {
      copyButton.classList.remove("copied");
      feedback.textContent = "";
    }, 3000);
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

if ("IntersectionObserver" in window && matchMedia("(prefers-reduced-motion: no-preference)").matches) {
  const observer = new IntersectionObserver(entries => {
    for (const entry of entries) entry.target.classList.toggle("outside", !entry.isIntersecting);
  });
  document.documentElement.classList.add("motion");
  document.querySelectorAll(".reveal").forEach(element => observer.observe(element));
}
