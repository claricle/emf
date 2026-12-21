# frozen_string_literal: true

require "spec_helper"
require_relative "../../../support/emf_plus_records"

RSpec.describe "EMF+ text records inline brush color" do
  include Eikogram::Emf::SpecSupport::EmfPlusRecords

  def decode_record(bytes)
    Eikogram::Emf::EmfPlus::Records.decode(Eikogram::Emf::EmfPlus::Parser.call(bytes).first)
  end

  let(:argb) { 0x80302010 }
  let(:expected) { { alpha: 0x80, red: 0x30, green: 0x20, blue: 0x10 } }
  let(:string_body) do
    [argb, 4, 1].pack("V3") + [1.0, 2.0, 3.0, 4.0].pack("e4") + "A\x00\x00\x00".b
  end
  let(:driver_body) do
    [argb, 1, 0, 1].pack("V4") + [0x41].pack("v") + [1.0, 2.0].pack("e2") + "\x00\x00".b
  end

  it "returns the ARGB color of a DrawString with the S flag set" do
    color = decode_record(record(0x401C, string_body, flags: 0x8002)).brush_color

    expect(color).to be_a(Eikogram::Emf::EmfPlus::Records::Primitives::ARGB).and have_attributes(expected)
  end

  it "returns nil for a DrawString whose brush_id is an object id" do
    expect(decode_record(record(0x401C, string_body, flags: 0x0002)).brush_color).to be_nil
  end

  it "returns the ARGB color of a DrawDriverString with the S flag set" do
    color = decode_record(record(0x4036, driver_body, flags: 0x8004)).brush_color

    expect(color).to be_a(Eikogram::Emf::EmfPlus::Records::Primitives::ARGB).and have_attributes(expected)
  end

  it "returns nil for a DrawDriverString whose brush_id is an object id" do
    expect(decode_record(record(0x4036, driver_body, flags: 0x0004)).brush_color).to be_nil
  end
end

RSpec.describe Eikogram::Emf::EmfPlus::Objects::Brush do
  let(:first) { 0x80302010 }
  let(:second) { 0x40A0B0C0 }
  let(:third) { 0x00112233 }
  let(:preset) { 0xFF445566 }

  def decode(type, data)
    bytes = [0xDBC01002, type].pack("V2") + data
    logical = Struct.new(:object_type, :data).new(1, bytes)
    Eikogram::Emf::EmfPlus::Objects.decode(logical)
  end

  def tuples(brush)
    brush.colors.map(&:to_srgb_tuple)
  end

  def blend_data
    [2, 0.0, 1.0, preset, first].pack("Ve2V2")
  end

  def linear_gradient(flags, optional_data = "".b)
    [flags, 0, 0.0, 0.0, 10.0, 20.0, first, second, 0, 0].pack("Vl<e4V4") + optional_data
  end

  it "exposes the solid color as frozen integer RGBA and reports no gamma correction" do
    brush = decode(0, [first].pack("V"))
    color, = brush.colors
    tuple = color.to_srgb_tuple

    expect(brush.colors.size).to eq(1)
    expect(tuple).to eql([48, 32, 16, 128])
    expect(tuple).to be_frozen
    expect(color).not_to be_linear
    expect(brush).not_to be_gamma_corrected
  end

  it "returns foreground then background for hatch brushes" do
    brush = decode(1, [7, first, second].pack("V3"))

    expect(tuples(brush)).to eq([[48, 32, 16, 128], [160, 176, 192, 64]])
    expect(brush).not_to be_gamma_corrected
  end

  it "reports the texture gamma flag without treating image data as brush colors" do
    texture = decode(2, [0x180, 3].pack("Vl<") + "IMG!".b)

    expect(texture.colors).to be_empty
    expect(texture).to be_gamma_corrected
    expect(decode(2, [0x100, 3].pack("Vl<") + "IMG!".b)).not_to be_gamma_corrected
  end

  it "returns linear-gradient endpoints followed by preset blend colors regardless of gamma" do
    corrected = decode(4, linear_gradient(0x84, blend_data))
    uncorrected = decode(4, linear_gradient(0x04, blend_data))

    expect(tuples(corrected)).to eq([[48, 32, 16, 128], [160, 176, 192, 64], [68, 85, 102, 255], [48, 32, 16, 128]])
    expect(tuples(uncorrected)).to eq(tuples(corrected))
    expect(corrected).to be_gamma_corrected
    expect(uncorrected).not_to be_gamma_corrected
  end

  it "returns only endpoints for a linear gradient with blend factors" do
    factors = [2, 0.0, 1.0, 0.25, 0.75].pack("Ve4")
    brush = decode(4, linear_gradient(0x08, factors))

    expect(tuples(brush)).to eq([[48, 32, 16, 128], [160, 176, 192, 64]])
  end

  it "returns path-gradient center, surrounding colors, and preset blend colors" do
    data = [0x84, 0, first, 1.5, 2.5, 2, second, third, 2, 0.0, 0.0, 3.0, 4.0].pack("Vl<Ve2V3l<e4")
    brush = decode(3, data + blend_data)

    expect(tuples(brush)).to eq([[48, 32, 16, 128], [160, 176, 192, 64], [17, 34, 51, 0],
                                 [68, 85, 102, 255], [48, 32, 16, 128]])
    expect(brush).to be_gamma_corrected
  end

  it "returns no colors or gamma correction for an unknown brush type" do
    brush = decode(9, [0x80].pack("V"))

    expect(brush.colors).to be_empty
    expect(brush).not_to be_gamma_corrected
  end
end
