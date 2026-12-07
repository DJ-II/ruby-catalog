require 'uri'

class SalesforceContactForm
  include ActiveModel::Model
  include ActiveModel::Attributes

  TOPICS = {
    'business_solutions' => 'Business solutions',
    'custom_integration' => 'Custom integration',
    'training_support' => 'Training and support',
    'other' => 'Other'
  }.freeze

  attribute :account_name, :string
  attribute :first_name, :string
  attribute :last_name, :string
  attribute :email, :string
  attribute :phone, :string
  attribute :job_title, :string
  attribute :topic, :string
  attribute :message, :string
  attribute :confirmation, :string

  validates :account_name, presence: true, length: { maximum: 255 }
  validates :first_name, length: { maximum: 40 }
  validates :last_name, presence: true, length: { maximum: 80 }
  validates :email, presence: true, length: { maximum: 80 }, format: { with: URI::MailTo::EMAIL_REGEXP }
  validates :phone, :job_title, length: { maximum: 40 }
  validates :topic, inclusion: { in: TOPICS.keys }
  validates :message, length: { maximum: 2000 }
  validates :confirmation, acceptance: { accept: '1', allow_nil: false }

  def initialize(attributes = {})
    super
    %i[account_name first_name last_name email phone job_title topic message].each { |field| public_send(:"#{field}=", public_send(field).to_s.strip) }
  end

  def account_attributes
    { 'Name' => account_name }
  end

  def contact_attributes
    { 'FirstName' => first_name, 'LastName' => last_name, 'Email' => email, 'Phone' => phone, 'Title' => job_title, 'Description' => inquiry_description }.reject { |_, value| value.empty? }
  end

  private

  def inquiry_description
    ["Inquiry topic: #{TOPICS.fetch(topic)}", message.presence].compact.join("\n\n")
  end
end
