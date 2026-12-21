module Garnet::UI::Declarative
  record Item, id : String, values : Hash(String, String), height : Float32? = nil

  class CollectionSchema
    getter fields : Hash(String, String)
    getter samples : Array(Item)

    def initialize(fields : Hash(String, String), samples = [] of Item)
      @fields = fields.dup
      @fields.each do |key, kind|
        if key.blank? || key.in?("id", "selected") || !kind.in?("number", "boolean", "text", "texture")
          raise ArgumentError.new("Invalid item field '#{key}' of type #{kind}")
        end
      end
      @samples = snapshot(samples)
    end

    def bindings
      fields.to_h { |key, type| {"item.#{key}", type} }.merge({"item.id" => "text", "item.selected" => "boolean"})
    end

    def create(items = @samples)
      Collection.new(self, items)
    end

    def snapshot(items)
      seen = Set(String).new
      items.map do |item|
        raise ArgumentError.new("Duplicate or blank item ID '#{item.id}'") if item.id.blank? || !seen.add?(item.id)
        validate(item)
        Item.new(item.id, item.values.dup, item.height)
      end
    end

    private def validate(item)
      if height = item.height
        raise ArgumentError.new("Invalid height for '#{item.id}'") unless height.finite? && height.in?(1_f32..16384_f32)
      end
      fields.each do |key, kind|
        value = item.values[key]?
        unless value && ModelSchema.valid_value?(kind, value)
          raise ArgumentError.new("Invalid #{kind} field '#{key}' for '#{item.id}'")
        end
      end
      raise ArgumentError.new("Unexpected field for '#{item.id}'") if fields.size != item.values.size
    end
  end

  class Collection
    enum State
      Ready
      Loading
      Error
    end

    getter schema : CollectionSchema
    getter items : Array(Item)
    getter revision = 0_u64
    getter selected : String?
    property state = State::Ready

    def initialize(@schema, items)
      @items = @schema.snapshot(items)
    end

    def replace(items : Array(Item)) : Nil
      @items = @schema.snapshot(items)
      @selected = nil unless @items.any?(&.id.==(@selected))
      @state = State::Ready
      @revision &+= 1
    end

    def select(id : String?) : Nil
      raise ArgumentError.new("Unknown item '#{id}'") if id && !@items.any?(&.id.==(id))
      @selected = id
    end
  end

  # Each widget owns its projection. Sorting or filtering never mutates game data.
  private class ItemView
    getter rows = [] of Item
    getter offsets = [0_f32]
    getter columns : Int32
    getter source : Collection
    @last : Tuple(UInt64, Collection::State, String)?

    def initialize(@source, @spec : NodeSpec, @filter : Target(String)?)
      @columns = @spec.number("columns", 1_f32).to_i
    end

    # Keep the first visible item in the top row when the panel changes
    # width. Variable-height rows have different offsets after regrouping.
    def fit(width : Float32, scroll : ScrollPosition) : Bool
      columns = @spec.collection_columns(width)
      return false if columns == @columns
      top = scroll.offset
      first = (@offsets.bsearch_index { |y| y > top } || @offsets.size) - 1
      anchor = first * @columns
      delta = top - @offsets[first]
      @columns = columns
      measure
      row = anchor // columns
      if row + 1 < @offsets.size
        scroll.offset = @offsets[row] + {delta, @offsets[row + 1] - @offsets[row] - 1}.min
      end
      true
    end

    def count : Int32
      query = @filter.try(&.read.strip.downcase) || ""
      stamp = {@source.revision, @source.state, query}
      if stamp != @last
        @rows = project(query)
        measure
        @last = stamp
      end
      @offsets.size - 1
    end

    private def project(query)
      return [] of Item unless @source.state.ready?
      rows = @source.items
      rows = rows.select { |item| item.values.any? { |_, value| value.downcase.includes?(query) } } unless query.empty?
      if field = @spec.attributes["sort_by"]?.try(&.as_s)
        rows = if @source.schema.fields[field]? == "number"
                 rows.sort_by { |item| {item.values[field].to_f32, item.id} }
               else
                 rows.sort_by { |item| {item.values[field]?.to_s.downcase, item.id} }
               end
      end
      @spec.flag?("descending") ? rows.reverse : rows
    end

    private def measure
      @offsets = [0_f32]
      default = @spec.number("row_height", 44_f32)
      @rows.each_slice(@columns) do |group|
        height = group.max_of { |item| item.height || default }
        @offsets << @offsets.last + height
      end
    end

    property list : Entity?

    def reveal(slot, column, direction) : String?
      if slot[Box]?.try(&.writing_direction.rtl?) && (direction.left? || direction.right?)
        direction = direction.left? ? FocusDirection::Right : FocusDirection::Left
      end
      return if direction.left? && column.zero?
      return if direction.right? && column + 1 >= columns
      index = slot[RowIndex].value * columns + column
      index += case direction
               in .up?    then -columns
               in .down?  then columns
               in .left?  then -1
               in .right? then 1
               end
      return unless index.in?(0...rows.size)
      scroll_to(index // columns)
      "#{@spec.test_id || @spec.id}.#{rows[index].id}"
    end

    private def scroll_to(row)
      list = @list || return
      height = list[Box].rect.height
      position = list[Scroll].position
      if offsets[row] < position.offset
        position.offset = offsets[row]
      elsif offsets[row + 1] > position.offset + height
        position.offset = {offsets[row], offsets[row + 1] - height}.min
      end
    end

    def at(slot, column) : Item?
      index = slot[RowIndex].value
      @rows[index * @columns + column]? if index >= 0
    end

    def status
      case @source.state
      when .loading? then @spec.attributes["loading_text"]?.try(&.as_s) || "Loading…"
      when .error?   then @spec.attributes["error_text"]?.try(&.as_s) || "Could not load items"
      else                @spec.attributes["empty_text"]?.try(&.as_s) || "No items"
      end
    end
  end
end
