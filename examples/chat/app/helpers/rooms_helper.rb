module RoomsHelper
  # The room's name; a direct room is named after its other members, as
  # the viewer sees it ("Ann, Bob"), or after the viewer when alone. The
  # members are sorted here, not by the query, so that a list of rooms
  # loaded with their users runs none for each.
  def room_title(room, viewer)
    case room
    when Room
      return room.name.to_s unless room.direct?

      names = Array.new(0) { "" }
      me = ""
      room.users.to_a.sort_by { |u| u.name.to_s }.each do |user|
        if user.id == viewer_id(viewer)
          me = user.name.to_s
        else
          names << user.name.to_s
        end
      end
      names.empty? ? me : names.join(", ")
    else
      ""
    end
  end

  # A message's text as HTML: escaped, with links made clickable,
  # @mentions marked and line breaks kept.
  def format_body(text)
    Cybertrain::SafeString.of(MessageFormat.html(Cybertrain::Cast.str(text), Array.new(0) { "" }))
  end

  # The round initials badge of a user; its colour is one of twelve
  # (.avatar--hue-N in the stylesheet), from the id.
  def avatar(user)
    case user
    when User
      Cybertrain::Html.tag("span", { class: "avatar avatar--hue-#{user.avatar_hue / 30}", title: user.name.to_s }, user.initials)
    else
      Cybertrain::Html.tag("span", { class: "avatar" }, "?")
    end
  end

  # A message's boosts grouped by content, in the order first given:
  # one Hash per group with "content", "count" and "names" (who gave it).
  def boost_groups(message)
    groups = Array.new(0) { { "" => "" } }
    case message
    when Message
      order = Array.new(0) { "" }
      names = { "" => Array.new(0) { "" } }
      names.delete("")
      message.boosts.to_a.each do |boost|
        key = boost.content.to_s
        unless names.key?(key)
          order << key
          names[key] = Array.new(0) { "" }
        end
        names[key] << boost.user.name.to_s
      end
      order.each do |key|
        list = names[key]
        groups << { "content" => key, "count" => list.size.to_s, "names" => list.join(", ") }
      end
    end
    groups
  end

  # The choices of the involvement menu, as [label, value] pairs.
  def involvement_choices
    Membership::INVOLVEMENTS.map { |value| [I18n.t("memberships.involvement.#{value}"), value] }
  end

  private

  def viewer_id(viewer)
    case viewer
    when User then viewer.id
    else 0
    end
  end
end
