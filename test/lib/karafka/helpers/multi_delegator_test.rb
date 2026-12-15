# frozen_string_literal: true

describe_current do
  # Minitest reserves `methods`
  let(:method_names) { [:"m1#{rand(1000)}", :"m2#{rand(1000)}"] }

  2.times do |i|
    let(:"target#{i + 1}") do
      meth = {}
      method_names.each do |method|
        meth[method] = rand
      end

      Struct.new(*meth.keys).new(*meth.values)
    end
  end

  describe "delegation" do
    let(:delegator) do
      described_class
        .delegate(*method_names)
        .to(target1, target2)
    end

    it "delegates to all" do
      method_names.each do |mname|
        target1.expects(mname)
        target2.expects(mname)

        delegator.send(mname)
      end
    end
  end
end
