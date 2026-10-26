# frozen_string_literal: true

module Mcp
  module Tools
    module Read
      # Renders an ELN structure SVG as a PNG with RMagick: white background, empty margins trimmed, even padding,
      # aspect ratio kept, longest edge equal to the requested size.
      module SvgPng
        MAX_BYTES = 5 * 1024 * 1024
        BASE_DENSITY = 96.0 # dpi ImageMagick assumes for SVG
        MAX_ZOOM = 4.0 # cap on re-rendering a small drawing larger, to bound memory
        TRIM_FUZZ = '2%'
        PADDING_RATIO = 0.04
        MIN_PADDING = 8
        EXTERNAL_REFERENCE = /(?:href\s*=\s*|url\(\s*)["']?\s*(?!data:|#|["')])\S/i.freeze
        ENTITY_DECLARATION = /<!ENTITY/i.freeze

        module_function

        # @param svg [String] SVG markup from the ELN image store
        # @param size [Integer] longest edge of the PNG in px
        # @return [String] PNG bytes
        def render(svg, size)
          check_safe!(svg)
          padding = [(size * PADDING_RATIO).round, MIN_PADDING].max
          inner = [size - (2 * padding), 1].max
          content = fit_content(svg, inner)
          framed = frame(content.resize_to_fit(inner, inner), padding)
          framed.to_blob { |info| info.format = 'PNG24' } # fixed 8-bit RGB; plain PNG may pick a 1-bit palette
        rescue Magick::ImageMagickError => e
          raise ToolError, "Could not render the structure image: #{e.message.to_s.lines.first&.strip}"
        end

        def check_safe!(svg)
          raise ToolError, 'The structure image is too large to render' if svg.bytesize > MAX_BYTES
          return unless svg.match?(EXTERNAL_REFERENCE) || svg.match?(ENTITY_DECLARATION)

          raise ToolError, 'The structure image references external resources and is not rendered'
        end

        # Renders the whole drawing, trims it, and re-renders at the density where the trimmed drawing fills +inner+.
        def fit_content(svg, inner)
          density = fitting_density(svg, inner)
          content = trim(flatten(rasterize(svg, density)))
          zoom = [inner.to_f / [content.columns, content.rows].max, MAX_ZOOM].min
          return content if (zoom - 1).abs < 0.02

          trim(flatten(rasterize(svg, (density * zoom).clamp(1, 4800))))
        end

        # Density at which the whole drawing, margins included, is +size+ px on its longest edge.
        def fitting_density(svg, size)
          intrinsic = Magick::Image.from_blob(svg) { |info| info.format = 'SVG' }.first
          (BASE_DENSITY * size / [intrinsic.columns, intrinsic.rows].max).clamp(1, 4800)
        end

        def rasterize(svg, density)
          Magick::Image.from_blob(svg) do |info|
            info.format = 'SVG'
            info.density = "#{density}x#{density}"
            info.background_color = 'white'
          end.first
        end

        def flatten(image)
          canvas = Magick::Image.new(image.columns, image.rows) { |info| info.background_color = 'white' }
          canvas.composite(image, Magick::CenterGravity, Magick::OverCompositeOp)
        end

        # Removes the uniform white margin; an all-white image is returned as it is.
        def trim(image)
          image.fuzz = TRIM_FUZZ
          trimmed = image.trim(true)
          trimmed.columns < 2 || trimmed.rows < 2 ? image : trimmed
        end

        def frame(image, padding)
          canvas = Magick::Image.new(image.columns + (2 * padding), image.rows + (2 * padding)) do |info|
            info.background_color = 'white'
          end
          canvas.composite(image, Magick::CenterGravity, Magick::OverCompositeOp)
        end
      end
    end
  end
end
