require 'test_helper'

class SalesforceContactsTest < ActionDispatch::IntegrationTest
  class FakeClient
    class << self
      attr_accessor :calls, :available, :error

      def configured?
        available
      end
    end

    def create_account_and_contact(form)
      self.class.calls << [form.account_attributes, form.contact_attributes]
      raise self.class.error if self.class.error
      SalesforceClient::Result.new(account_id: '001000000000001AAA', contact_id: '003000000000001AAA')
    end
  end

  setup do
    @owner = User.create!(username: 'crm_owner', email: 'crm-owner@example.test', password: 'TestingPass123')
    @other = User.create!(username: 'crm_other', email: 'crm-other@example.test', password: 'TestingPass123')
    @admin = User.create!(username: 'crm_admin', email: 'crm-admin@example.test', password: 'TestingPass123', admin: true)
    @original_client = SalesforceContactsController.client_class
    SalesforceContactsController.client_class = FakeClient
    FakeClient.calls = []
    FakeClient.available = true
    FakeClient.error = nil
  end

  teardown do
    SalesforceContactsController.client_class = @original_client
  end

  test 'guest cannot see the action or submit the form' do
    get user_path(@owner)
    assert_select "a[href='#{new_user_salesforce_contact_path(@owner)}']", count: 0
    get new_user_salesforce_contact_path(@owner)
    assert_redirected_to login_path
    post user_salesforce_contact_path(@owner), params: valid_params
    assert_redirected_to login_path
    assert_empty FakeClient.calls
  end

  test 'another ordinary user cannot access the form or create CRM records' do
    sign_in(@other)
    get user_path(@owner)
    assert_select "a[href='#{new_user_salesforce_contact_path(@owner)}']", count: 0
    get new_user_salesforce_contact_path(@owner)
    assert_redirected_to user_path(@owner)
    post user_salesforce_contact_path(@owner), params: valid_params
    assert_redirected_to user_path(@owner)
    assert_empty FakeClient.calls
  end

  test 'owner sees profile action and can create linked records' do
    sign_in(@owner)
    get user_path(@owner)
    assert_select "a[href='#{new_user_salesforce_contact_path(@owner)}']", count: 1
    get new_user_salesforce_contact_path(@owner)
    assert_response :success
    assert_select 'input[name="salesforce_contact_form[email]"][value=?]', @owner.email
    post user_salesforce_contact_path(@owner), params: valid_params
    assert_redirected_to user_path(@owner)
    assert_equal 1, FakeClient.calls.size
    assert_equal({ 'Name' => 'Demo Company' }, FakeClient.calls.first.first)
    assert_equal 'Demo', FakeClient.calls.first.last['LastName']
    assert_equal "Inquiry topic: Business solutions\n\nWe need inventory management.", FakeClient.calls.first.last['Description']
    follow_redirect!
    assert_includes response.body, 'Your business inquiry has been submitted successfully.'
    assert_not_includes response.body, '001000000000001AAA'
    assert_not_includes response.body, '003000000000001AAA'
  end

  test 'admin can access another profile form with its email prefilled' do
    sign_in(@admin)
    get new_user_salesforce_contact_path(@owner)
    assert_response :success
    assert_select 'input[name="salesforce_contact_form[email]"][value=?]', @owner.email
    post user_salesforce_contact_path(@owner), params: valid_params
    assert_redirected_to user_path(@owner)
    assert_equal 1, FakeClient.calls.size
  end

  test 'invalid data and missing confirmation never call Salesforce' do
    sign_in(@owner)
    post user_salesforce_contact_path(@owner), params: { salesforce_contact_form: { account_name: '', last_name: '', email: 'bad' } }
    assert_response :unprocessable_entity
    assert_empty FakeClient.calls
    post user_salesforce_contact_path(@owner), params: { salesforce_contact_form: valid_params[:salesforce_contact_form].except(:confirmation) }
    assert_response :unprocessable_entity
    assert_empty FakeClient.calls
  end

  test 'unconfigured Salesforce does not accept submissions' do
    sign_in(@owner)
    FakeClient.available = false
    post user_salesforce_contact_path(@owner), params: valid_params
    assert_response :service_unavailable
    assert_empty FakeClient.calls
  end

  test 'unknown remote outcome is reported without retrying' do
    sign_in(@owner)
    FakeClient.error = SalesforceClient::UnknownOutcome
    post user_salesforce_contact_path(@owner), params: valid_params
    assert_response :bad_gateway
    assert_equal 1, FakeClient.calls.size
    assert_includes response.body, 'Contact the administrator before trying again'
  end

  test 'duplicate contact displays a specific translated error without retrying' do
    sign_in(@owner)
    FakeClient.error = SalesforceClient::DuplicateContact
    post user_salesforce_contact_path(@owner), params: valid_params
    assert_response :unprocessable_entity
    assert_includes response.body, I18n.t('salesforce.duplicate_contact', locale: :en)
    assert_equal 1, FakeClient.calls.size
    assert_select 'input[name="salesforce_contact_form[email]"][value=?]', 'alex@example.test'
  end

  test 'other Salesforce rejections retain the generic error' do
    sign_in(@owner)
    FakeClient.error = SalesforceClient::Rejected
    post user_salesforce_contact_path(@owner), params: valid_params
    assert_response :unprocessable_entity
    assert_includes response.body, I18n.t('salesforce.rejected', locale: :en)
    assert_not_includes response.body, I18n.t('salesforce.duplicate_contact', locale: :en)
    assert_equal 1, FakeClient.calls.size
  end

  test 'CRM rate limiter blocks a fourth submission within ten minutes' do
    sign_in(@owner)
    3.times do
      post user_salesforce_contact_path(@owner), params: valid_params
      assert_redirected_to user_path(@owner)
    end
    post user_salesforce_contact_path(@owner), params: valid_params
    assert_response :too_many_requests
    assert_equal 3, FakeClient.calls.size
    assert response.headers['Retry-After'].to_i.positive?
  end

  test 'missing or unknown topic and oversized message are rejected' do
    sign_in(@owner)
    [ { topic: '' }, { topic: 'invalid' }, { message: 'x' * 2001 } ].each do |changes|
      post user_salesforce_contact_path(@owner), params: { salesforce_contact_form: valid_params[:salesforce_contact_form].merge(changes) }
      assert_response :unprocessable_entity
    end
    assert_empty FakeClient.calls
  end

  test 'topic alone is saved when the optional message is blank' do
    sign_in(@owner)
    post user_salesforce_contact_path(@owner), params: { salesforce_contact_form: valid_params[:salesforce_contact_form].merge(topic: 'training_support', message: '  ') }
    assert_redirected_to user_path(@owner)
    assert_equal 'Inquiry topic: Training and support', FakeClient.calls.first.last['Description']
  end

  private

  def valid_params
    { salesforce_contact_form: { account_name: 'Demo Company', first_name: 'Alex', last_name: 'Demo', email: 'alex@example.test', phone: '', job_title: 'Tester', topic: 'business_solutions', message: 'We need inventory management.', confirmation: '1' } }
  end

  def sign_in(user)
    post login_path, params: { email: user.email, password: 'TestingPass123' }
    assert_redirected_to user_path(user)
  end
end
