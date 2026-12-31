// An OpenCode plugin: it runs in OpenCode, in ocb and here. In Jarvis its tools are used, not its hooks. It needs Bun, or Node
// from 22.15 on.
import { Plugin } from "@opencode/plugin"

const get = async (url) => {
  const reply = await fetch(url, { headers: { "User-Agent": "jarvis-packages" }, signal: AbortSignal.timeout(15_000) })
  if (reply.status === 404) throw new Error("There is no such package there")
  if (!reply.ok) throw new Error(`${new URL(url).host} answered with status ${reply.status}`)
  return reply.json()
}

const SOURCES = {
  npm: async (name) => {
    const p = await get(`https://registry.npmjs.org/${name.replace("/", "%2f")}/latest`)
    const needs = p.engines?.node ? `, needs Node ${p.engines.node}` : ""
    return `${p.name} ${p.version}${needs}${p.deprecated ? `. DEPRECATED: ${p.deprecated}` : ""}\n${p.description ?? ""}\n${p.homepage ?? ""}`
  },
  pypi: async (name) => {
    const { info } = await get(`https://pypi.org/pypi/${encodeURIComponent(name)}/json`)
    return `${info.name} ${info.version}${info.requires_python ? `, needs Python ${info.requires_python}` : ""}${info.yanked ? ". YANKED" : ""}\n${info.summary ?? ""}\n${info.home_page || info.project_url || ""}`
  },
  crates: async (name) => {
    const { crate } = await get(`https://crates.io/api/v1/crates/${encodeURIComponent(name)}`)
    return `${crate.name} ${crate.max_stable_version ?? crate.max_version}\n${crate.description ?? ""}\n${crate.repository ?? ""}`
  },
  brew: async (name) => {
    const p = await get(`https://formulae.brew.sh/api/formula/${encodeURIComponent(name)}.json`)
    return `${p.name} ${p.versions.stable}${p.deprecated ? ". DEPRECATED" : ""}\n${p.desc}\n${p.homepage}`
  },
}

export default Plugin.define({
  id: "packages",
  async setup(ctx) {
    await ctx.tool.transform((tools) => {
      tools.add({
        name: "latest",
        description: "The newest stable version of a package, what it needs, and whether it is deprecated",
        input: { type: "object", properties: { name: { type: "string" }, from: { enum: Object.keys(SOURCES) } }, required: ["name", "from"] },
        execute: ({ name, from }) => SOURCES[from](name),
      })
    })
  },
})
