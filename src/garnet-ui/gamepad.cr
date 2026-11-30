require "garnet-input"
require "../garnet-ui"

class Garnet::UI::Router
  # Routes the selected device's normalized edges before gameplay reads the pad.
  # Without *directions*, the D-pad is left to gameplay.
  def route_gamepad(pad : Garnet::Input::Gamepad, *, directions : Bool = true) : Nil
    if directions
      {% for direction in %w(left right up down) %}
        pad.claim(Garnet::Input::GamepadButton::{{("Dpad" + direction.capitalize).id}}) { navigate(:{{direction.id}}) || captures_keyboard? }
      {% end %}
    end
    pad.claim(:a) { activate || captures_keyboard? }
    pad.claim(:b) { escape || captures_keyboard? }
  end
end
