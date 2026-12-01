(() => {
  const reducedMotion = window.matchMedia("(prefers-reduced-motion: reduce)");
  const previewDetails = {
    library: {
      title: "Steam 游戏库",
      caption: "游戏与常用入口，集中在库中。",
      src: "./assets/screenshots/library.png",
      alt: "FlSteamLua 游戏库的实际客户端截图。",
      label: "游戏库",
    },
    sources: {
      title: "内容来源",
      caption: "按游戏选择内容来源，再进行导入。",
      src: "./assets/screenshots/content-sources.png",
      alt: "FlSteamLua 内容来源页的实际客户端截图。",
      label: "内容来源",
    },
    tools: {
      title: "工具中心",
      caption: "文件转换与常用工具，各有清楚入口。",
      src: "./assets/screenshots/tools.png",
      alt: "FlSteamLua 工具中心的实际客户端截图。",
      label: "工具中心",
    },
  };

  const previewTabs = [...document.querySelectorAll("[data-preview]")];
  const previewImage = document.querySelector("#preview-image");
  const previewPanel = document.querySelector("#preview-panel");
  const previewOpen = document.querySelector("#preview-open");
  const previewZoom = document.querySelector("#preview-zoom");
  const previewTitle = document.querySelector("#preview-title");
  const previewCaption = document.querySelector("#preview-caption-text");

  const activatePreview = (tab, focus = false) => {
    const details = previewDetails[tab.dataset.preview];
    if (!details || !previewImage) return;

    for (const item of previewTabs) {
      const selected = item === tab;
      item.setAttribute("aria-selected", String(selected));
      item.tabIndex = selected ? 0 : -1;
    }
    if (focus) tab.focus();
    if (previewPanel) previewPanel.setAttribute("aria-labelledby", tab.id);

    previewImage.classList.add("is-changing");
    previewImage.src = details.src;
    previewImage.alt = details.alt;
    if (previewOpen) {
      previewOpen.href = details.src;
      previewOpen.setAttribute("aria-label", `放大查看${details.label}界面`);
    }
    if (previewZoom) {
      previewZoom.href = details.src;
      previewZoom.setAttribute("aria-label", `放大查看${details.label}截图`);
    }
    if (previewTitle) previewTitle.textContent = details.title;
    if (previewCaption) previewCaption.textContent = details.caption;

    const settle = () => previewImage.classList.remove("is-changing");
    previewImage.addEventListener("load", settle, { once: true });
    previewImage.addEventListener("error", settle, { once: true });
    if (previewImage.complete) requestAnimationFrame(settle);
  };

  for (const tab of previewTabs) {
    tab.addEventListener("click", () => activatePreview(tab));
    tab.addEventListener("keydown", (event) => {
      const index = previewTabs.indexOf(tab);
      let nextIndex;
      if (event.key === "ArrowRight" || event.key === "ArrowDown") {
        nextIndex = (index + 1) % previewTabs.length;
      } else if (event.key === "ArrowLeft" || event.key === "ArrowUp") {
        nextIndex = (index - 1 + previewTabs.length) % previewTabs.length;
      } else if (event.key === "Home") {
        nextIndex = 0;
      } else if (event.key === "End") {
        nextIndex = previewTabs.length - 1;
      } else {
        return;
      }
      event.preventDefault();
      activatePreview(previewTabs[nextIndex], true);
    });
  }

  const updateReadingProgress = () => {
    const scrollable = document.documentElement.scrollHeight - window.innerHeight;
    const progress = scrollable > 0 ? (window.scrollY / scrollable) * 100 : 0;
    document.documentElement.style.setProperty(
      "--reading-progress",
      `${Math.min(100, Math.max(0, progress))}%`,
    );
  };
  window.addEventListener("scroll", updateReadingProgress, { passive: true });
  window.addEventListener("resize", updateReadingProgress, { passive: true });
  updateReadingProgress();

  if (!reducedMotion.matches && "IntersectionObserver" in window) {
    document.documentElement.classList.add("motion-ready");
    const revealObserver = new IntersectionObserver(
      (entries, observer) => {
        for (const entry of entries) {
          if (entry.isIntersecting) {
            entry.target.classList.add("is-visible");
            observer.unobserve(entry.target);
          }
        }
      },
      { rootMargin: "0px 0px -48px 0px", threshold: 0.08 },
    );

    for (const element of document.querySelectorAll(
      ".section-heading, .feature, .about-copy, .download-brand, .download > .button, .community-links article",
    )) {
      element.classList.add("reveal");
      revealObserver.observe(element);
    }
  }
})();
