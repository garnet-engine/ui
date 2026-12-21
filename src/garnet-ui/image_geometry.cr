module Garnet::UI::Declarative
  # All coordinates are integer pixels in the upright content of the
  # supplied texture region. Atlas offsets and packing stay with the host.
  class ImageGeometry
    record Crop, x : Int32, y : Int32, width : Int32, height : Int32 do
      def fits?(width, height)
        x.to_i64 + self.width <= width && y.to_i64 + self.height <= height
      end

      def region(source)
        if source.rotated
          Graphics::TextureRegion.new(source.texture, source.x + source.width - y - height, source.y + x, height, width, rotated: true)
        else
          Graphics::TextureRegion.new(source.texture, source.x + x, source.y + y, width, height)
        end
      end
    end

    record Slices, left : Int32, top : Int32, right : Int32, bottom : Int32 do
      def fits?(width, height)
        left.to_i64 + right <= width && top.to_i64 + bottom <= height
      end

      def sliced?
        left > 0 || top > 0 || right > 0 || bottom > 0
      end
    end

    getter crop : Crop?
    getter slices : Slices

    def initialize(attributes, @id : String)
      @crop = attributes["crop"]?.try { |value| parse_crop(value) }
      @slices = parse_slices(attributes["slice"]?)
      raise ArgumentError.new("Cannot mask a sliced image") if attributes["mask"]? && slices.sliced?
      if box = crop
        raise ArgumentError.new("Image slice exceeds crop on #{@id}") unless slices.fits?(box.width, box.height)
      end
    end

    private def pixel(value, property)
      number = value.try(&.as_i64?)
      raise ArgumentError.new("Invalid image #{property} on #{@id}") unless number && number.in?(0..Int32::MAX)
      number.to_i32
    end

    private def parse_crop(value)
      data = value.as_h?
      raise ArgumentError.new("Invalid image crop on #{@id}") unless data && data.size == 4
      x, y, w, h = {"x", "y", "width", "height"}.map { |key| pixel(data[key]?, "crop") }
      raise ArgumentError.new("Empty image crop on #{@id}") if w.zero? || h.zero?
      Crop.new(x, y, w, h)
    end

    private def parse_slices(value)
      if data = value.try(&.as_h?)
        keys = {"left", "top", "right", "bottom"}
        raise ArgumentError.new("Invalid image slice on #{@id}") unless data.each_key.all? { |key| keys.includes?(key) }
        Slices.new(*keys.map { |key| data[key]?.try { |v| pixel(v, "slice") } || 0 })
      else
        edge = value ? pixel(value, "slice") : 0
        Slices.new(edge, edge, edge, edge)
      end
    end

    def resolve(source : Graphics::TextureRegion) : Graphics::TextureRegion?
      width, height = source.rotated ? {source.height, source.width} : {source.width, source.height}
      if box = crop
        box.region(source) if box.fits?(width, height)
      elsif slices.fits?(width, height)
        source
      end
    end

    def resolve!(source : Graphics::TextureRegion)
      resolve(source) || raise ArgumentError.new("Image crop or slice exceeds source on #{@id}")
    end
  end
end
