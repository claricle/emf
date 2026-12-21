# frozen_string_literal: true

require "spec_helper"
require_relative "../../support/emf_plus_generated_fixtures"

RSpec.describe Eikogram::Emf::ColorContext do
  def fixtures = Eikogram::Emf::SpecSupport::EmfPlusGeneratedFixtures

  def lcs_srgb = 0x73524742

  def icm_mode_record(mode) = [98, 12, mode].pack("V3")

  def save_dc = [33, 8].pack("V2")

  def restore_dc(count) = [34, 12, count].pack("V2l<")

  def select_colorspace(handle) = [100, 12, handle].pack("V3")

  def delete_colorspace(handle) = [101, 12, handle].pack("V3")

  def rectangle = [43, 24, 0, 0, 10, 10].pack("V2l<4")

  # EMR_CREATECOLORSPACEW: ihCS, LogColorSpaceW (588 bytes), dwFlags, cbData, Data.
  def create_colorspace_w(handle, type:, intent:, filename: "", profile: "".b)
    endpoints = (1..9).to_a.pack("V9")
    name = filename.encode("UTF-16LE").b.ljust(520, "\0")
    lcs = [0x50534F43, 0x400, 588, type, intent].pack("V3l<2") + endpoints + [0x10000, 0x20000, 0x30000].pack("V3") + name
    data = profile.b + ("\0" * (-profile.bytesize % 4))
    body = [handle].pack("V") + lcs + [profile.empty? ? 0 : 1, profile.bytesize].pack("V2") + data
    [122, 8 + body.bytesize].pack("V2") + body
  end

  def icm_profile_w(name)
    bytes = "#{name}\0".encode("UTF-16LE").b
    body = [0, bytes.bytesize, 0].pack("V3") + bytes
    [113, 8 + body.bytesize].pack("V2") + body
  end

  def emr_file(*records)
    body = records.join.b + fixtures::EOF_RECORD
    fixtures.header_bytes(88 + body.bytesize, records.size + 2) + body
  end

  # Offsets of each record in an emr_file built from these records.
  def offsets(*records) = records.each_with_object([88]) { |record, list| list << (list.last + record.bytesize) }

  def context(bytes) = described_class.call(Eikogram::Emf.parse(bytes))

  describe "the ICM state at each drawing record" do
    let(:records) do
      [rectangle, icm_mode_record(2),
       create_colorspace_w(1, type: 0, intent: 4, filename: "a.icc", profile: "ICC!"),
       create_colorspace_w(2, type: lcs_srgb, intent: 2),
       select_colorspace(1), rectangle, save_dc, select_colorspace(2), rectangle,
       restore_dc(-1), rectangle, delete_colorspace(1), rectangle, icm_mode_record(1), rectangle]
    end
    let(:at) { offsets(*records) }
    let(:result) { context(emr_file(*records)) }

    it "starts with ICM off and the default color space" do
      expect(result[at[0]]).to have_attributes(icm_mode: :off, color_space: nil, profile: nil)
    end

    it "reports the selected color space and its LogColorSpace fields" do
      space = result[at[5]].color_space
      expect(result[at[5]].icm_mode).to eq(:on)
      expect(space).to have_attributes(handle: 1, type: :calibrated_rgb, intent: :images,
                                       gamma: [0x10000, 0x20000, 0x30000], filename: "a.icc", profile: "ICC!")
      expect(space.endpoints).to eq([[1, 2, 3], [4, 5, 6], [7, 8, 9]])
    end

    it "switches color space after SaveDC and restores it with RestoreDC" do
      expect(result[at[8]].color_space).to have_attributes(handle: 2, type: :srgb, intent: :graphics,
                                                           filename: nil, profile: nil)
      expect(result[at[10]].color_space.handle).to eq(1)
    end

    it "keeps the selected color space after DeleteColorspace and follows SetIcmMode off" do
      expect(result[at[12]]).to have_attributes(icm_mode: :on, color_space: have_attributes(handle: 1))
      expect(result[at[14]]).to have_attributes(icm_mode: :off, color_space: have_attributes(handle: 1))
    end

    it "gives the state a record runs under, before its own change" do
      expect(result[at[4]].color_space).to be_nil
      expect(result[at[1]].icm_mode).to eq(:off)
    end

    it "reports no diagnostics for a well-formed stream" do
      expect(result.diagnostics).to be_empty
    end
  end

  it "tracks the profile set by SetIcmProfileW" do
    records = [icm_profile_w("sRGB.icm"), rectangle]
    result = context(emr_file(*records))
    expect(result[offsets(*records)[1]].profile).to have_attributes(name: "sRGB.icm", data: nil)
  end

  describe "diagnostics" do
    it "reports a SetColorspace with an unknown handle and keeps the current state" do
      records = [select_colorspace(7), rectangle]
      result = context(emr_file(*records))
      expect(result.diagnostics).to contain_exactly(
        have_attributes(class: described_class::Diagnostic, code: :unknown_handle, handle: 7,
                        offset: 88, type_id: 100)
      )
      expect(result[offsets(*records)[1]].color_space).to be_nil
    end

    it "reports a SetColorspace naming a deleted handle" do
      records = [create_colorspace_w(3, type: lcs_srgb, intent: 1), delete_colorspace(3), select_colorspace(3)]
      expect(context(emr_file(*records)).diagnostics.map { |d| [d.code, d.handle] }).to eq([[:deleted_handle, 3]])
    end

    it "reports a DeleteColorspace of an unknown handle, an unknown ICM mode and an unmatched RestoreDC" do
      codes = context(emr_file(delete_colorspace(9), icm_mode_record(42), restore_dc(-1))).diagnostics.map(&:code)
      expect(codes).to eq(%i[unknown_handle unknown_icm_mode invalid_restore])
    end

    it "reports a truncated color space record instead of raising" do
      short = [122, 16, 1, 0].pack("V4")
      expect { context(emr_file(short, rectangle)) }.not_to raise_error
      expect(context(emr_file(short, rectangle)).diagnostics.map(&:code)).to eq([:truncated])
    end
  end
end
