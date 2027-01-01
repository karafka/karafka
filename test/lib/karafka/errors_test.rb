# frozen_string_literal: true

describe_current do
  describe "BaseError" do
    let(:error) { described_class::BaseError }

    it { assert_operator error, :<, StandardError }
  end

  describe "NonMatchingRouteError" do
    let(:error) { described_class::NonMatchingRouteError }

    it { assert_operator error, :<, described_class::BaseError }
  end

  describe "InvalidConfigurationError" do
    let(:error) { described_class::InvalidConfigurationError }

    it { assert_operator error, :<, described_class::BaseError }
  end

  describe "InvalidArgumentError" do
    let(:error) { described_class::InvalidArgumentError }

    it { assert_operator error, :<, described_class::InvalidConfigurationError }
  end

  describe "MissingBootFileError" do
    let(:error) { described_class::MissingBootFileError }

    it { assert_operator error, :<, described_class::BaseError }
  end

  describe "ForcefulShutdownError" do
    let(:error) { described_class::ForcefulShutdownError }

    it { assert_operator error, :<, described_class::BaseError }
  end

  describe "TopicNotFoundError" do
    let(:error) { described_class::TopicNotFoundError }

    it { assert_operator error, :<, described_class::BaseError }
  end

  describe "ConsumerGroupNotFoundError" do
    let(:error) { described_class::ConsumerGroupNotFoundError }

    it { assert_operator error, :<, described_class::BaseError }
  end

  describe "CommandValidationError" do
    let(:error) { described_class::CommandValidationError }

    it { assert_operator error, :<, described_class::BaseError }
  end

  describe "InvalidLicenseTokenError" do
    let(:error) { described_class::InvalidLicenseTokenError }

    it { assert_operator error, :<, described_class::BaseError }
  end

  describe "InvalidRealOffsetUsageError" do
    let(:error) { described_class::InvalidRealOffsetUsageError }

    it { assert_operator error, :<, described_class::BaseError }
  end

  describe "InvalidTimeBasedOffsetError" do
    let(:error) { described_class::InvalidTimeBasedOffsetError }

    it { assert_operator error, :<, described_class::BaseError }
  end

  describe "ConsumerGroupNotEmptyError" do
    let(:error) { described_class::ConsumerGroupNotEmptyError }

    it { assert_operator error, :<, described_class::BaseError }
  end

  describe "ConsumerGroupSubscribedToTopicError" do
    let(:error) { described_class::ConsumerGroupSubscribedToTopicError }

    it { assert_operator error, :<, described_class::BaseError }
  end

  describe "ProFeatureRequiredError" do
    let(:error) { described_class::ProFeatureRequiredError }

    it { assert_operator error, :<, described_class::BaseError }
  end
end
