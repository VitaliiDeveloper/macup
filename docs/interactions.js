const repositoryLink = document.querySelector(".md-header__source a")
if (repositoryLink) document.querySelector(".md-header__option")?.before(repositoryLink)

for (const code of document.querySelectorAll("article td code")) {
  const command = code.textContent
  if (!/^(?:macup(?: |$)|[a-z][a-z0-9-]* [a-z-])/.test(command)) continue

  const button = document.createElement("button")
  button.type = "button"
  button.className = "md-code__button"
  button.dataset.mdType = "copy"
  button.dataset.clipboardText = command
  button.title = "Copy command"
  button.setAttribute("aria-label", `Copy ${command}`)

  const group = document.createElement("span")
  group.className = "table-command"
  code.replaceWith(group)
  group.append(code, button)
}

for (const section of document.querySelectorAll("article details")) {
  section.addEventListener("toggle", async () => {
    if (section.open) return
    const collapse = section.getAnimations().find(animation => animation.transitionProperty === "grid-template-rows")
    if (!collapse) return

    const content = section.querySelectorAll(":scope > :not(summary)")
    for (const element of content) element.inert = true
    await Promise.allSettled([collapse.finished])
    for (const element of content) element.inert = false
  })
}
