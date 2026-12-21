# frozen_string_literal: true

# The library of the emf-rs workspace (github.com/eikogram/eikogram-emf-rs), whose
# eikogram-emf-ffi crate speaks the record ABI bound in Eikogram::Emf::Native::RecordLibrary. CI
# names it in EMF_TEST_RECORD_ABI_LIBRARY; a local run finds a build of a
# sibling checkout.
module Eikogram
  module Emf
    module SpecSupport
      module RecordLibraryPath
        module_function

        def call(root)
          ENV.fetch("EMF_TEST_RECORD_ABI_LIBRARY") { sibling(root) }
        end

        def sibling(root)
          extension = RbConfig::CONFIG.fetch("host_os").include?("darwin") ? "dylib" : "so"
          %w[release debug].filter_map do |profile|
            path = File.expand_path("emf-rs/target/#{profile}/libeikogram_emf_ffi.#{extension}", File.dirname(root))
            path if File.file?(path)
          end.first
        end
      end
    end
  end
end

# Unset EMF_TEST_RECORD_ABI_LIBRARY skips; a configured path that is not a file fails.
RSpec.shared_context "with record ABI library" do
  let(:record_library) { Eikogram::Emf::SpecSupport::RecordLibraryPath.call(File.expand_path("../..", __dir__)) }

  before do
    skip "set EMF_TEST_RECORD_ABI_LIBRARY to run record ABI specs (#{record_library})" unless record_library && File.file?(record_library)
    expect(File.file?(record_library)).to be(true), "EMF_TEST_RECORD_ABI_LIBRARY is not a file: #{record_library}"
  end
end
