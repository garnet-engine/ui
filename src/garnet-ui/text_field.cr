require "unibreak"

module Garnet::UI
  class TextInputError < ArgumentError
  end

  enum TextCommand
    Left
    Right
    WordLeft
    WordRight
    Home
    End
    DocumentStart
    DocumentEnd
    PageUp
    PageDown
    Backspace
    Delete
    SelectAll
    Undo
    Redo
    Up
    Down
    Newline
    Tab
    Backtab
    Save
    Complete
    Escape
    ToggleComment
    DuplicateLine
  end

  # Protocol for custom text-editing controls (such as code editors) to
  # participate natively in `Router` keyboard, clipboard, tab, and escape routing.
  module TextInputHandler
    abstract def insert_text(value : String) : Bool
    abstract def handle_command(command : TextCommand, extend_selection : Bool) : Bool
    abstract def copy_selection(&write : String ->) : Bool
    abstract def cut_selection(&write : String ->) : Bool

    def handle_escape : Bool
      false
    end

    def handle_tab(reverse : Bool) : Bool
      handle_command(reverse ? TextCommand::Backtab : TextCommand::Tab, false)
    end

    def value_text : String?
      nil
    end
  end

  struct TextInputHost < Garnet::Component
    getter handler : TextInputHandler

    def initialize(@handler)
    end
  end

  # UTF-8 editing with grapheme-boundary selections.
  class TextBuffer
    private record Edit, text : String, anchor : Int32, cursor : Int32
    private HISTORY_LIMIT = 64
    @undo = [] of Edit
    @redo = [] of Edit
    getter text : String
    getter cursor : Int32
    getter anchor : Int32
    getter composition : String?
    getter? multiline : Bool
    # Increments whenever `#text` changes, so readers can tell by comparing it.
    getter revision : UInt64 = 0_u64

    @breaks : Array(Int32)

    def initialize(@text = "", @max_bytes : Int32 = 4096, *, @multiline = false)
      if !(1..65_536).includes?(@max_bytes)
        raise ArgumentError.new("Text field byte limit must be within 1 and 65536")
      end
      validate(@text)
      @breaks = boundaries(@text)
      @cursor = @anchor = @text.bytesize
    end

    def selection : Range(Int32, Int32)
      first, last = {@anchor, @cursor}.minmax
      first...last
    end

    def selected_text : String?
      range = selection
      @text.byte_slice(range.begin, range.size) unless range.empty?
    end

    def cut(&write : String ->) : Nil
      return unless value = selected_text
      yield value
      replace(selection, "")
    end

    def select(anchor : Int32, cursor : Int32) : Nil
      unless @breaks.includes?(anchor) && @breaks.includes?(cursor)
        raise ArgumentError.new("Text selection must use grapheme boundaries")
      end
      cancel_composition
      @anchor, @cursor = anchor, cursor
    end

    def preedit(value : String) : Nil
      validate(value)
      range = selection
      check_size(text.bytesize - (range.end - range.begin) + value.bytesize)
      @composition = value
    end

    def cancel_composition : Nil
      @composition = nil
    end

    def display : String
      value = @composition
      value ? replacing(selection, value) : @text
    end

    def commit(value : String) : Nil
      replace(selection, value)
    end

    def replace_all(value : String) : Nil
      replace(0...@text.bytesize, value) unless value == @text
    end

    # Native hosts supply UTF-8 byte offsets in the committed snapshot.
    def native_edit(value : String, first : Int32, last : Int32, marked : String?) : Nil
      validate(value)
      unless 0 <= first <= last <= value.bytesize
        raise TextInputError.new("Native text selection is outside its snapshot")
      end
      breaks = boundaries(value)
      anchor = breaks.min_by { |point| (point - first).abs }
      cursor = breaks.min_by { |point| (point - last).abs }
      if marked
        validate(marked)
        check_size(value.bytesize - (cursor - anchor).abs + marked.bytesize)
      end
      replace_all(value)
      self.select(anchor, cursor)
      preedit(marked) if marked
    end

    def command(command : TextCommand, extend_selection : Bool = false) : Nil
      cancel_composition
      range = selection
      case command
      when .select_all?
        self.select(0, @text.bytesize)
      when .document_start?
        move(0, extend_selection)
      when .document_end?
        move(@text.bytesize, extend_selection)
      when .home?
        move(multiline? ? line_edge(false) : 0, extend_selection)
      when .end?
        move(multiline? ? line_edge(true) : @text.bytesize, extend_selection)
      when .up?, .down?
        move_line(command.up? ? -1 : 1, extend_selection) if multiline?
      when .newline?
        commit("\n") if multiline?
      when .left?
        move(!extend_selection && range.begin != range.end ? range.begin : previous, extend_selection)
      when .right?
        move(!extend_selection && range.begin != range.end ? range.end : following, extend_selection)
      when .word_left?
        move(word_boundary(-1), extend_selection)
      when .word_right?
        move(word_boundary(1), extend_selection)
      when .backspace?
        replace(range.begin == range.end ? (previous...@cursor) : range, "")
      when .delete?
        replace(range.begin == range.end ? (@cursor...following) : range, "")
      when .undo?
        restore(@undo, @redo)
      when .redo?
        restore(@redo, @undo)
      else
      end
    end

    protected def nearest(offset : Int32) : Int32
      @breaks.min_by { |point| (point - offset).abs }
    end

    private def previous : Int32
      @breaks.reverse_each.find { |point| point < @cursor } || 0
    end

    private def following : Int32
      @breaks.find { |point| point > @cursor } || @text.bytesize
    end

    private def word_boundary(direction : Int32) : Int32
      idx = break_index(@cursor)
      if direction < 0
        return 0 if idx <= 0
        idx -= 1
        while idx > 0 && @text.byte_slice(@breaks[idx], @breaks[idx + 1] - @breaks[idx]).strip.empty?
          idx -= 1
        end
        while idx > 0
          ch = @text.byte_slice(@breaks[idx - 1], @breaks[idx] - @breaks[idx - 1])
          break unless ch.each_char.all? { |c| c.alphanumeric? || c == '_' }
          idx -= 1
        end
        @breaks[idx]
      else
        max_idx = @breaks.size - 1
        return @text.bytesize if idx >= max_idx
        while idx < max_idx && @text.byte_slice(@breaks[idx], @breaks[idx + 1] - @breaks[idx]).strip.empty?
          idx += 1
        end
        while idx < max_idx
          ch = @text.byte_slice(@breaks[idx], @breaks[idx + 1] - @breaks[idx])
          break unless ch.each_char.all? { |c| c.alphanumeric? || c == '_' }
          idx += 1
        end
        @breaks[idx]
      end
    end

    private def move(offset : Int32, extend_selection : Bool)
      @cursor = offset
      @anchor = offset unless extend_selection
    end

    private def line_starts : Array(Int32)
      lines = [0]
      @text.to_slice.each_with_index { |byte, index| lines << index + 1 if byte == 10 }
      lines
    end

    private def line_edge(ending : Bool) : Int32
      starts = line_starts
      next_line = starts.bsearch_index { |start| start > @cursor } || starts.size
      ending ? (starts[next_line]?.try { |start| start - 1 } || @text.bytesize) : starts[next_line - 1]
    end

    private def move_line(direction : Int32, extend_selection : Bool) : Nil
      starts = line_starts
      current = (starts.bsearch_index { |start| start > @cursor } || starts.size) - 1
      destination = current + direction
      return unless 0 <= destination < starts.size
      column = break_index(@cursor) - break_index(starts[current])
      limit = starts[destination + 1]?.try { |start| start - 1 } || @text.bytesize
      index = {break_index(starts[destination]) + column, break_index(limit)}.min
      move(@breaks[index], extend_selection)
    end

    private def break_index(offset : Int32) : Int32
      @breaks.bsearch_index { |point| point >= offset }.not_nil!
    end

    private def replace(range : Range(Int32, Int32), value : String)
      validate(value)
      check_size(text.bytesize - (range.end - range.begin) + value.bytesize)
      next_text = replacing(range, value)
      next_breaks = boundaries(next_text)
      if next_text != @text
        @undo.shift if @undo.size >= HISTORY_LIMIT
        @undo << Edit.new(@text, @anchor, @cursor)
        @redo.clear
      end
      end_offset = range.begin + value.bytesize
      @text = next_text
      @breaks = next_breaks
      @cursor = @anchor = @breaks.find { |point| point >= end_offset }.not_nil!
      cancel_composition
      @revision &+= 1
    end

    private def restore(from : Array(Edit), to : Array(Edit)) : Nil
      return unless edit = from.pop?
      to << Edit.new(@text, @anchor, @cursor)
      @text, @anchor, @cursor = edit.text, edit.anchor, edit.cursor
      @breaks = boundaries(@text)
      @revision &+= 1
    end

    private def replacing(range : Range(Int32, Int32), value : String) : String
      String.build do |output|
        output << @text.byte_slice(0, range.begin) << value
        output << @text.byte_slice(range.end, @text.bytesize - range.end)
      end
    end

    private def boundaries(value : String) : Array(Int32)
      [0] + Unibreak::GraphemeBreaks.new(value).offsets.reject { |offset| offset == 0 }
    end

    private def validate(value : String)
      check_size(value.bytesize)
      unless value.valid_encoding? && value.each_char.none? do |character|
               next false if multiline? && character == '\n'
               character.ord < 32 || character.ord == 127 || character == '\u2028' || character == '\u2029'
             end
        raise TextInputError.new("Text field requires printable UTF-8")
      end
    end

    private def check_size(size : Int32)
      raise TextInputError.new("Text field byte limit exceeded") if size > @max_bytes
    end
  end

  class TextField
    getter buffer : TextBuffer
    @label : Label?
    @offset = 0_f32
    @scroll_y = 0_f32
    @cached_frame_key : Tuple(UInt64, Int32, Int32, String?, Float32, Float32, Float32, Float32, Bool)?
    @cached_frame : TextFieldFrame?

    def initialize(value : String, @family : Text::FontFamily, @size = 18_f32,
                   @color : Garnet::Color = Garnet::Color::WHITE, max_bytes : Int32 = 4096, *, multiline = false)
      @buffer = TextBuffer.new(value, max_bytes, multiline: multiline)
    end

    protected def frame(width : Float32, height : Float32, inset : Float32, focused : Bool, top : Float32 = inset) : TextFieldFrame
      composing = buffer.composition
      cache_key = {buffer.revision, buffer.cursor, buffer.anchor, composing, width, height, inset, top, focused}
      if (cached = @cached_frame) && @cached_frame_key == cache_key
        return cached
      end
      display = buffer.display
      label = @label
      if !label || label.text != display
        label = Label.new(display, @family, @size, @color)
        @label = label
      end
      wrap_width = buffer.multiline? ? width : 1_000_000_f32
      paragraph = label.paragraph(wrap_width)
      selected = buffer.selection
      caret = composing ? selected.begin + composing.bytesize : buffer.cursor
      selected = selected.begin...caret if composing
      position = caret_position(paragraph, caret)
      x = position.try(&.x) || paragraph.width
      if focused
        @offset = x - width + 1_f32 if x >= @offset + width
        @offset = x if x < @offset
        if buffer.multiline? && position
          @scroll_y = position.top + position.height - height if position.top + position.height > @scroll_y + height
          @scroll_y = position.top if position.top < @scroll_y
        end
      end
      @offset = @offset.clamp(0_f32, {paragraph.width - width + 1_f32, 0_f32}.max)
      @scroll_y = @scroll_y.clamp(0_f32, {paragraph.height - height, 0_f32}.max)
      built = TextFieldFrame.new(self, paragraph, label.drawing(wrap_width), @offset, @scroll_y,
        inset, focused ? position : nil, focused ? selected : (0...0), !!composing, top)
      @cached_frame_key = cache_key
      @cached_frame = built
      built
    end

    private def caret_position(paragraph : Text::Paragraph, offset : Int32) : Text::CaretPosition?
      exact = paragraph.position(Text::Caret.new(offset, :downstream))
      return exact if exact

      # Shapers can represent several graphemes as one glyph, as in a ligature.
      paragraph.lines.each do |line|
        line.runs.each do |positioned|
          positioned.run.glyphs.each do |glyph|
            first = positioned.byte_start + glyph.byte_start
            last = positioned.byte_start + glyph.byte_end
            next unless first < offset < last
            breaks = Unibreak::GraphemeBreaks.new(paragraph.text.byte_slice(first, last - first)).offsets
            index = breaks.index(offset - first)
            next unless index
            fraction = (index + 1).to_f32 / breaks.size
            fraction = 1_f32 - fraction if positioned.run.direction.rtl?
            x = positioned.x + glyph.x + glyph.advance_x * fraction
            return Text::CaretPosition.new(x, line.top, line.height, line.baseline)
          end
        end
      end
      nil
    end
  end

  struct Editable < Garnet::Component
    getter field : TextField

    def initialize(@field)
    end
  end

  # Opt a text field into submitting on Enter. Shift+Enter still edits the
  # buffer, and accepting marked text never submits the field.
  struct SubmitOnEnter < Garnet::Component
    getter callback : Proc(Nil)

    def initialize(&@callback : -> Nil)
    end
  end

  # Geometry retained by the presented UI frame.
  struct TextFieldFrame
    getter field : TextField

    def initialize(@field, @paragraph : Text::Paragraph, @drawing : Graphics::Drawing,
                   @offset : Float32, @scroll_y : Float32, @inset : Float32, @caret : Text::CaretPosition?,
                   @selection : Range(Int32, Int32), @composing : Bool, @top : Float32 = @inset)
    end

    protected def cache_hash : UInt64
      {@drawing.object_id, @offset, @scroll_y, @caret, @selection.begin, @selection.end, @composing}.hash
    end

    protected def select(x : Float32, y : Float32, extend_selection = false) : Nil
      buffer = field.buffer
      return unless buffer.text == @paragraph.text
      caret = @paragraph.hit_test(x - @inset + @offset, y - @top + @scroll_y)
      offset = buffer.nearest(caret.byte_offset)
      buffer.select(extend_selection ? buffer.anchor : offset, offset)
    end

    protected def caret_rect : Layout::Rect?
      caret = @caret || return
      Layout::Rect.new(@inset + caret.x - @offset, @top + caret.top - @scroll_y, 1_f32, caret.height)
    end

    protected def draw(canvas : Graphics::Recorder) : Nil
      canvas.save do
        canvas.translate(-@offset, -@scroll_y)
        draw_selection(canvas)
        canvas.draw(@drawing)
        if caret = @caret
          rect(canvas, caret.x, caret.top, 1_f32, caret.height, Garnet::Color::WHITE)
        end
      end
    end

    private def draw_selection(canvas : Graphics::Recorder)
      return if @selection.begin == @selection.end
      color = Garnet::Color.new(0.16_f32, 0.42_f32, 0.72_f32, 0.78_f32)
      @paragraph.lines.each do |line|
        line.runs.each do |positioned|
          positioned.run.glyphs.each do |glyph|
            first = positioned.byte_start + glyph.byte_start
            last = positioned.byte_start + glyph.byte_end
            next unless first < @selection.end && last > @selection.begin
            x = positioned.x + glyph.x
            if @composing
              rect(canvas, x, line.top + line.height - 1_f32, glyph.advance_x, 1_f32, color)
            else
              rect(canvas, x, line.top, glyph.advance_x, line.height, color)
            end
          end
        end
      end
    end

    private def rect(canvas : Graphics::Recorder, x : Float32, y : Float32, w : Float32, h : Float32, color : Garnet::Color)
      canvas.save do
        canvas.translate(x, y)
        canvas.scale(w, h)
        canvas.draw_mesh(Graphics::Drawing::QUAD,
          Graphics::Material.new(Graphics::TextureRegion.new(Graphics::Drawing.white), tint: color))
      end
    end
  end
end
