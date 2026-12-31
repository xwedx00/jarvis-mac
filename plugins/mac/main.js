// Mac control in the JavaScript that every Mac brings along (osascript -l JavaScript). Jarvis starts this for each call with
// {"tool", "input"} as the only argument. What `run` returns is printed and is the answer; an error becomes a failure.
// The first call that touches Reminders or another app makes macOS ask the user once, for Jarvis.

function run(argv) {
  const { tool, input } = JSON.parse(argv[argv.length - 1])
  if (!Object.hasOwn(TOOLS, tool)) throw new Error("There is no tool " + tool)
  return TOOLS[tool](input)
}

function system() {
  const app = Application.currentApplication()
  app.includeStandardAdditions = true
  return app
}

// "2027-01-31 15:00" or "2027-01-31", in the time of this Mac. A day alone means nine o'clock.
function moment(text) {
  const m = /^(\d{4})-(\d\d)-(\d\d)(?:[ T](\d\d?):(\d\d))?/.exec(text)
  if (!m) throw new Error("`when` has to look like 2027-01-31 15:00")
  return new Date(+m[1], +m[2] - 1, +m[3], m[4] ? +m[4] : 9, m[5] ? +m[5] : 0)
}

const TOOLS = {
  volume({ level, mute }) {
    const mac = system()
    if (level !== undefined) mac.setVolume(null, { outputVolume: Math.max(0, Math.min(100, Math.round(level))) })
    if (mute !== undefined) mac.setVolume(null, { outputMuted: mute })
    const now = mac.getVolumeSettings()
    return `Volume ${now.outputVolume}${now.outputMuted ? ", muted" : ""}`
  },

  app({ do: what, name }) {
    if (what === "list") {
      const open = Application("System Events").processes.whose({ backgroundOnly: false }).name()
      return "Open: " + open.join(", ")
    }
    if (!name) throw new Error("`name` is missing")
    const app = Application(name)
    if (what === "open") {
      app.activate()
      return name + " is open"
    }
    if (!app.running()) return name + " wasn't open"
    // The app itself asks about work that isn't saved.
    app.quit()
    return name + " was asked to quit"
  },

  remind({ text, when, list }) {
    const app = Application("Reminders")
    const to = list ? app.lists.byName(list) : app.defaultList()
    const what = { name: text }
    if (when) what.dueDate = what.remindMeDate = moment(when)
    to.reminders.push(app.Reminder(what))
    return `Reminder in ${to.name()}: ${text}${when ? ", " + when : ""}`
  },

  reminders({ list }) {
    const app = Application("Reminders")
    const from = list ? app.lists.byName(list) : app.defaultList()
    const open = from.reminders.whose({ completed: false })
    const names = open.name()
    const dates = open.dueDate()
    const lines = names.map((n, i) => `- ${n}${dates[i] ? " (" + dates[i].toLocaleString() + ")" : ""}`)
    return lines.length ? lines.slice(0, 50).join("\n") : "There are no open reminders in " + from.name()
  },

  clipboard({ text }) {
    const mac = system()
    if (text === undefined) return String(mac.theClipboard())
    mac.setTheClipboardTo(text)
    return "It is in the clipboard"
  },

  notify({ text, title }) {
    system().displayNotification(text, { withTitle: title || "Jarvis" })
    return "Shown"
  },
}
