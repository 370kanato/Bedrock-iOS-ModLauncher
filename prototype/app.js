const picker = document.querySelector("#mod-file");
const list = document.querySelector("#mod-list");
const count = document.querySelector("#mod-count");
let selectedFiles = [];

function render() {
  count.textContent = selectedFiles.length + " 件";
  if (!selectedFiles.length) {
    list.innerHTML = '<div class="empty"><div class="empty-icon">◇</div><strong>まだMODがありません</strong><p>上のボタンからファイルを追加してみよう。</p></div>';
    return;
  }
  list.replaceChildren();
  selectedFiles.forEach((file) => {
    const card = document.createElement("article");
    card.className = "mod-card";
    const icon = document.createElement("div");
    icon.className = "file-icon";
    icon.textContent = "◇";
    const info = document.createElement("div");
    info.className = "mod-info";
    const name = document.createElement("strong");
    name.textContent = file.name;
    const detail = document.createElement("small");
    detail.textContent = formatSize(file.size) + " • " + extension(file.name);
    info.append(name, detail);
    card.append(icon, info);
    list.append(card);
  });
}

function formatSize(bytes) {
  if (bytes < 1024) return bytes + " B";
  if (bytes < 1024 * 1024) return (bytes / 1024).toFixed(1) + " KB";
  return (bytes / (1024 * 1024)).toFixed(1) + " MB";
}
function extension(name) {
  const parts = name.split(".");
  return parts.length > 1 ? parts.pop().toUpperCase() : "FILE";
}
picker.addEventListener("change", () => {
  const incoming = Array.from(picker.files || []);
  for (const file of incoming) {
    if (!selectedFiles.some((item) => item.name === file.name && item.size === file.size)) {
      selectedFiles.push(file);
    }
  }
  render();
  picker.value = "";
});
render();