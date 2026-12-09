const installButton = document.getElementById("install-app-btn");
const installHelp = document.getElementById("install-help");
let deferredInstallPrompt = null;

const isStandalone =
  window.matchMedia("(display-mode: standalone)").matches ||
  window.navigator.standalone === true;
const isIos =
  /iphone|ipad|ipod/i.test(window.navigator.userAgent) ||
  (window.navigator.platform === "MacIntel" && window.navigator.maxTouchPoints > 1);

if (isIos && !isStandalone) {
  installButton.textContent = "إضافة للشاشة";
  installButton.classList.remove("hidden");
}

window.addEventListener("beforeinstallprompt", (event) => {
  event.preventDefault();
  deferredInstallPrompt = event;
  installButton.textContent = "تثبيت التطبيق";
  installButton.classList.remove("hidden");
});

installButton.addEventListener("click", async () => {
  if (!deferredInstallPrompt) {
    if (isIos && !isStandalone) installHelp.classList.remove("hidden");
    return;
  }

  const prompt = deferredInstallPrompt;
  deferredInstallPrompt = null;
  try {
    await prompt.prompt();
    await prompt.userChoice;
    installButton.classList.add("hidden");
  } catch (error) {
    console.error("Could not show the Studingo install prompt.", error);
  }
});

document.getElementById("install-help-close").addEventListener("click", () => {
  installHelp.classList.add("hidden");
});

window.addEventListener("appinstalled", () => {
  deferredInstallPrompt = null;
  installButton.classList.add("hidden");
  installHelp.classList.add("hidden");
});

if ("serviceWorker" in navigator) {
  navigator.serviceWorker
    .register("./service-worker.js", { updateViaCache: "none" })
    .then((registration) => registration.update())
    .catch((error) => {
      console.error("Could not update the Studingo service worker.", error);
    });
}
