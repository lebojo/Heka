fetch("https://api.github.com/repos/lebojo/Heka/releases/latest")
  .then((response) => (response.ok ? response.json() : null))
  .then((release) => {
    if (!release || !release.tag_name) return;
    const tag = release.tag_name.replace(/^v/, "");
    document.querySelectorAll("[data-version]").forEach((el) => {
      el.textContent = `v${tag}`;
    });
    const assets = release.assets || [];
    const archive =
      assets.find((asset) => asset.name === "Heka.zip") ||
      assets.find((asset) => asset.name.endsWith(".zip") && !/dsym/i.test(asset.name));
    if (!archive) return;
    document.querySelectorAll("[data-download]").forEach((el) => {
      el.href = archive.browser_download_url;
    });
    document.querySelectorAll("[data-download-name]").forEach((el) => {
      el.textContent = archive.name;
    });
  })
  .catch(() => {});

const approval = document.querySelector("[data-approval]");
const after = document.querySelector("[data-after]");
if (approval && after) {
  approval.addEventListener("click", (event) => {
    const button = event.target.closest("button");
    if (!button) return;
    if (button.hasAttribute("data-deny")) {
      approval.querySelector(".approval-title").textContent = "Denied. Claude stopped before running the command.";
      approval.querySelector(".approval-actions").remove();
      return;
    }
    approval.classList.add("is-out");
    approval.addEventListener("animationend", () => {
      approval.remove();
      after.hidden = false;
      after.classList.add("is-in");
    }, { once: true });
    // Reduced motion disables the animation, so animationend never fires.
    if (getComputedStyle(approval).animationName === "none") approval.dispatchEvent(new Event("animationend"));
  });
}
