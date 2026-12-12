# frozen_string_literal: true

source "https://rubygems.org"

gemspec

group :development do
  gem "fiddle", "~> 1.1"
  gem "leptris", "~> 1.9.399"
  gem "pry", "~> 0.14"
  gem "rake", "~> 13.0"
  # The native Rust extension (ext/emf_native): rake-compiler drives the compile
  # (`rake compile`) and rb_sys provides its extconf. Build-time only, deliberately
  # not a gemspec dependency: rb_sys 0.9 declares rake-compiler-dock at runtime, and
  # the source gem installs without a toolchain, a network, or a compiled extension.
  gem "rake-compiler"
  gem "rb_sys", "~> 0.9.130"
  gem "rspec", "~> 3.13"
  gem "rspec-collection_matchers"
  gem "rubocop", "~> 1.65"
  gem "rubocop-performance", "~> 1.21"
  gem "rubyzip", "~> 2.3"
end
