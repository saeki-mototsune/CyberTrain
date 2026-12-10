// Entry point for the import map (config/importmap.rb).
import "@hotwired/turbo"

// The room page: keep the newest message in view, send with Enter, and
// keep the current room marked as read and active in the sidebar while
// its messages arrive over the room's stream.
function currentRoomId() {
  const room = document.querySelector(".room")
  return room ? room.dataset.roomId : null
}

function nearBottom(el) {
  return el.scrollHeight - el.scrollTop - el.clientHeight < 120
}

function markSidebar() {
  const id = currentRoomId()
  document.querySelectorAll(".sidebar__item").forEach((item) => {
    const current = item.dataset.roomId === id
    item.classList.toggle("sidebar__item--active", current)
    if (current) item.classList.remove("sidebar__item--unread")
  })
}

// Message times in the viewer's own time zone.
function localizeTimes(root) {
  root.querySelectorAll("time[datetime]").forEach((el) => {
    const at = new Date(el.getAttribute("datetime"))
    if (isNaN(at)) return
    const text = at.toLocaleTimeString([], { hour: "2-digit", minute: "2-digit" })
    if (el.textContent !== text) el.textContent = text
  })
}

// The viewer's own messages show their edit and delete controls (every
// copy of a message has them: a broadcast is the same for everyone).
function markMine(root) {
  const me = document.body.dataset.userId
  root.querySelectorAll(".message").forEach((el) => {
    const mine = el.dataset.userId === me
    if (el.classList.contains("message--mine") !== mine) el.classList.toggle("message--mine", mine)
  })
}

function setUpRoom() {
  markSidebar()
  localizeTimes(document)
  markMine(document)
  const scroller = document.getElementById("room_messages")
  const list = document.getElementById("messages")
  if (!scroller || !list) return

  scroller.scrollTop = scroller.scrollHeight
  if (location.hash) {
    const target = document.getElementById(location.hash.slice(1))
    if (target) {
      target.classList.add("message--highlight")
      target.scrollIntoView({ block: "center" })
    }
  }
  new MutationObserver(() => {
    localizeTimes(list)
    markMine(list)
    if (nearBottom(scroller) || list.lastElementChild?.dataset.userId === document.body.dataset.userId) {
      scroller.scrollTop = scroller.scrollHeight
    }
  }).observe(list, { childList: true, subtree: true })
}

document.addEventListener("turbo:load", setUpRoom)

// The sidebar list changes under the user's stream: keep the marks.
document.addEventListener("turbo:before-stream-render", (event) => {
  const render = event.detail.render
  event.detail.render = async (stream) => {
    await render(stream)
    if (stream.target === "sidebar_rooms" || stream.target === "sidebar_directs") markSidebar()
  }
})

// Enter sends the message, Shift+Enter starts a new line.
document.addEventListener("keydown", (event) => {
  const input = event.target
  if (!(input instanceof HTMLTextAreaElement) || !input.classList.contains("composer__input")) return
  if (event.key !== "Enter" || event.shiftKey || event.isComposing) return

  event.preventDefault()
  if (input.value.trim() !== "") input.form.requestSubmit()
})
document.addEventListener("turbo:frame-load", (event) => {
  localizeTimes(event.target)
  markMine(event.target)
})
