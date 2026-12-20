require "../src/garnet-ui"

# Run once from shared editor and player startup. Only the player binds
# its persistence callback. Workshop creates isolated in-memory sessions.
module SettingsExample
  private alias D = Garnet::UI::Declarative
  private alias Property = D::WidgetProperty

  def self.register
    form = D::FormDefinition.new([
      Property.text("player", "Koa", label: "Player name"),
      Property.choice("display", "Windowed", %w[Windowed Fullscreen]),
      Property.boolean("music", true),
      Property.number("volume", 0.6, minimum: 0, maximum: 1),
    ]) do |draft|
      name = draft["player"].as_s.strip
      if name.empty?
        "Enter a player name."
      elsif name.size > 24
        "Use at most 24 characters."
      end
    end
    D::ModelSchema.register("example.settings", {} of String => String, form: form,
      scenarios: {"Quiet" => {"volume" => "0.15"}, "Missing name" => {"player" => ""}})
    form
  end
end
