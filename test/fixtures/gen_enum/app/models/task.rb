# String enums and the options (docs/design.md D136): state validates
# instead of raising; priority has a suffix and no scopes; kind a custom
# prefix, no instance methods, and allows nil.
class Task
  enum :state, { open: "open", closed: "closed", presence: "presence" }, validate: true
  enum :priority, [:low, :high], suffix: true, scopes: false
  enum(:kind, { bug: "b", feature: "f" }, prefix: :as, validate: { allow_nil: true }, instance_methods: false)
end
