-- Keep links to bundled manuals usable offline. Other repository guides open on GitHub.
function Link(link)
  local path, anchor = link.target:match("^([%w/_.-]+%.md)(#?.*)$")
  if path then
    local bundled = { ["CONFIGURATION.md"] = "configuration.html", ["TROUBLESHOOTING.md"] = "troubleshooting.html" }
    link.target = (bundled[path] or ("https://github.com/PhilipSchmid/textwarden/blob/main/" .. path)) .. anchor
    return link
  end
end
