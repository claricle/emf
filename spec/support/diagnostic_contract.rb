# frozen_string_literal: true

module DiagnosticContractSupport
  def diagnostic_parse(backend, bytes)
    previous = ENV.fetch("EMF_BACKEND", nil)
    ENV["EMF_BACKEND"] = backend
    expect(Eikogram::Emf::Backend).to receive(:selected).and_wrap_original do |original|
      selected = original.call
      if backend == "ruby"
        expect(selected.name).to eq("Eikogram::Emf::Backend::Ruby")
      else
        expect(selected).to be_a(Eikogram::Emf::Native::Adapter)
        expect(Eikogram::Emf::Emr::Parser).not_to receive(:call)
        expect(selected).to receive(:parse_emf).and_call_original
      end
      selected
    end
    Eikogram::Emf.parse(bytes)
  ensure
    ENV["EMF_BACKEND"] = previous
  end
end
