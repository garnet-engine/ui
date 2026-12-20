module Garnet::UI
  # Width-independent policy shared by static captions, live bindings and Workshop.
  struct Typography
    getter align : Text::TextAlign
    getter? break_words : Bool
    getter max_lines : Int32?

    def initialize(@align = Text::TextAlign::Start, @break_words = false,
                   @direction : Text::Direction? = nil, @language = "und",
                   @line_height : Float32? = nil, @max_lines : Int32? = nil)
      raise ArgumentError.new("Invalid line limit") if @max_lines.try { |limit| !limit.in?(1..4096) }
    end

    def style(size, width, wrap = Text::WrapMode::Word)
      Text::ParagraphStyle.new(size, width, wrap, @align, @direction, @language, @line_height)
    end

    def limited?(paragraph)
      if limit = @max_lines
        paragraph.width > paragraph.style.width || paragraph.lines.size > limit
      else
        false
      end
    end

    # Each candidate is shaped with the marker in place. Search logical
    # grapheme boundaries, so the marker also lands on the correct side in RTL.
    def fit(source, &)
      offsets = Unibreak::GraphemeBreaks.new(source, @language).offsets
      lo = 0
      hi = offsets.size - 1
      best = yield 0, true
      return yield 0, false if limited?(best)
      while lo < hi
        mid = (lo + hi + 1) // 2
        bytes = offsets[mid - 1]
        if bytes > 65_536 - "…".bytesize
          hi = mid - 1
          next
        end
        candidate = yield bytes, true
        if limited?(candidate)
          hi = mid - 1
        else
          best = candidate
          lo = mid
        end
      end
      best
    end
  end

  module Declarative
    # Register the same project faces, fallback order and icons in shared startup code.
    class FontLibrary
      @@families = {} of String => Text::RichFontSet

      def self.register(name : String, fonts : Text::FontFamily | Text::RichFontSet)
        raise ArgumentError.new("Duplicate or blank font family '#{name}'") if name.blank? || @@families.has_key?(name)
        @@families[name] = fonts.is_a?(Text::FontFamily) ? Text::RichFontSet.new(fonts) : fonts
      end

      def self.names
        @@families.keys.sort!
      end

      def self.fetch(name : String)
        @@families[name]? || raise ArgumentError.new("Unknown UI font family '#{name}'")
      end
    end

    struct StyleSpec
      def fonts(context)
        @extra["font_family"]?.try { |name| FontLibrary.fetch(name.as_s) } || context.fonts
      end

      def typography(context) : Typography
        align = @extra["text_align"]?.try { |key| Text::TextAlign.parse(key.as_s) } || Text::TextAlign::Start
        direction = @extra["text_direction"]?.try { |key| Text::Direction.parse?(key.as_s) }
        language = context.locale
        language = "und" unless language.ascii_only? && language.bytesize.in?(1..63)
        Typography.new(align, @extra["text_wrap"]? == "break_word", direction, language,
          scalar("line_height"), scalar("max_lines").try(&.to_i))
      end
    end
  end
end
