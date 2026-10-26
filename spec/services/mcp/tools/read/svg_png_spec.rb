# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Mcp::Tools::Read::SvgPng do
  let(:svg) do
    '<svg xmlns="http://www.w3.org/2000/svg" width="200" height="100" viewBox="0 0 200 100">' \
      '<rect x="20" y="20" width="160" height="60" fill="#336699"/></svg>'
  end

  def decode(png)
    Magick::Image.from_blob(png).first
  end

  def margins(image)
    image.fuzz = '2%'
    box = image.bounding_box
    [box.x, box.y, image.columns - box.x - box.width, image.rows - box.y - box.height]
  end

  it 'renders a PNG whose longest edge is the requested size, keeping the aspect ratio of the drawing' do
    image = decode(described_class.render(svg, 400))

    expect([image.format, image.columns]).to eq ['PNG', 400]
    expect(image.rows).to be_within(1).of(170) # 160 x 60 drawing plus 16 px padding on each side
  end

  it 'encodes an 8-bit RGB PNG' do
    width, _height, depth, color_type = described_class.render(svg, 100).byteslice(16, 10).unpack('NNCC')

    expect([width, depth, color_type]).to eq [100, 8, 2]
  end

  it 'scales a tall drawing by its height' do
    tall = '<svg xmlns="http://www.w3.org/2000/svg" width="100" height="200" viewBox="0 0 100 200">' \
           '<rect x="20" y="20" width="60" height="160" fill="#336699"/></svg>'

    image = decode(described_class.render(tall, 300))

    expect(image.rows).to eq 300
    expect(image.columns).to be_within(1).of(128)
  end

  it 'paints the background white and keeps the drawing' do
    image = decode(described_class.render(svg, 200))

    expect(image.pixel_color(1, 1).to_color).to eq 'white'
    expect(image.pixel_color(100, 40).to_color).not_to eq 'white'
  end

  it 'trims a large empty area and pads the drawing evenly' do
    tall_canvas = '<svg xmlns="http://www.w3.org/2000/svg" width="200" height="400" viewBox="0 0 200 400">' \
                  '<rect x="10" y="10" width="180" height="120" fill="#336699"/></svg>'

    image = decode(described_class.render(tall_canvas, 400))
    left, top, right, bottom = margins(image)

    expect(image.columns).to eq 400
    expect(image.rows).to be_within(2).of(278) # 3:2 drawing, not the 1:2 canvas
    expect([left, top, right, bottom]).to all(be_within(2).of(16))
  end

  it 'keeps a minimum padding of 8 px on small images' do
    image = decode(described_class.render(svg, 64))

    expect(margins(image)).to all(be_between(7, 10))
  end

  it 'returns an empty drawing as a plain white image' do
    blank = '<svg xmlns="http://www.w3.org/2000/svg" width="100" height="50"/>'

    image = decode(described_class.render(blank, 100))

    expect(image.pixel_color(50, 25).to_color).to eq 'white'
  end

  it 'refuses markup that references external files or declares entities' do
    external = svg.sub('<rect', '<image xlink:href="file:///etc/passwd" width="10" height="10"/><rect')
    styled = svg.sub('fill="#336699"', 'style="fill:url(http://example.com/x)"')
    entity = "<!DOCTYPE svg [<!ENTITY x SYSTEM \"file:///etc/passwd\">]>#{svg}"

    [external, styled, entity].each do |markup|
      expect { described_class.render(markup, 100) }.to raise_error(Mcp::ToolError, /external resources/)
    end
  end

  it 'accepts embedded data images and local references' do
    embedded = svg.sub('<rect', '<defs><linearGradient id="g"/></defs><rect fill="url(#g)"')

    expect(described_class.render(embedded, 100)).to start_with("\x89PNG".b)
  end

  it 'refuses oversized input and reports unrenderable input as a tool error' do
    expect { described_class.render(svg + (' ' * described_class::MAX_BYTES), 100) }
      .to raise_error(Mcp::ToolError, /too large/)
    expect { described_class.render('not an svg', 100) }.to raise_error(Mcp::ToolError, /Could not render/)
  end
end
