require 'minitest/autorun'
require_relative '../../app/services/salesforce_client'

class SalesforceClientTest < Minitest::Test
  Response = Struct.new(:code, :body)
  Form = Struct.new(:account_attributes, :contact_attributes)

  def setup
    @env = { 'SALESFORCE_MY_DOMAIN' => 'https://catalog-dev-ed.develop.my.salesforce.com', 'SALESFORCE_CLIENT_ID' => 'dummy-id', 'SALESFORCE_CLIENT_SECRET' => 'dummy-secret' }
    @form = Form.new({ 'Name' => 'Demo Company' }, { 'FirstName' => 'Alex', 'LastName' => 'Demo', 'Email' => 'alex@example.test', 'Description' => "Inquiry topic: Business solutions\n\nWe need inventory management." })
    @requests = []
    @responses = [Response.new('200', '{"access_token":"dummy-token"}'), Response.new('200', JSON.generate(composite_success))]
  end

  def test_creates_linked_account_and_contact_in_one_composite_request
    result = client.create_account_and_contact(@form)
    assert_equal '001000000000001AAA', result.account_id
    assert_equal '003000000000001AAA', result.contact_id
    assert_equal 2, @requests.size
    uri, token_request = @requests.first
    assert_equal @env['SALESFORCE_MY_DOMAIN'], uri.to_s
    assert_equal '/services/oauth2/token', token_request.path
    assert_equal 'client_credentials', URI.decode_www_form(token_request.body).to_h.fetch('grant_type')
    assert_equal 'dummy-secret', URI.decode_www_form(token_request.body).to_h.fetch('client_secret')
    _, request = @requests.last
    assert_equal '/services/data/v65.0/composite', request.path
    assert_equal 'Bearer dummy-token', request['Authorization']
    payload = JSON.parse(request.body)
    assert_equal true, payload['allOrNone']
    account, contact = payload['compositeRequest']
    assert_equal '/services/data/v65.0/sobjects/Account', account['url']
    assert_equal 'Demo Company', account['body']['Name']
    assert_equal '/services/data/v65.0/sobjects/Contact', contact['url']
    assert_equal '@{newAccount.id}', contact['body']['AccountId']
    assert_equal 'alex@example.test', contact['body']['Email']
    assert_equal @form.contact_attributes['Description'], contact['body']['Description']
  end

  def test_rejects_missing_or_unsafe_domain_configuration
    ['', 'http://example.my.salesforce.com', 'https://example.my.salesforce.com.evil.test', 'https://example.my.salesforce.com/path', 'https://example.my.salesforce.com:444'].each do |domain|
      assert_raises(SalesforceClient::ConfigurationError) { SalesforceClient.new(env: @env.merge('SALESFORCE_MY_DOMAIN' => domain)) }
    end
  end

  def test_authentication_error_stops_before_creating_records
    @responses[0] = Response.new('401', '{"error":"invalid_client"}')
    assert_raises(SalesforceClient::ConfigurationError) { client.create_account_and_contact(@form) }
    assert_equal 1, @requests.size
  end

  def test_composite_subrequest_error_is_not_treated_as_success
    @responses[1] = Response.new('200', JSON.generate({ compositeResponse: [{ referenceId: 'newAccount', httpStatusCode: 400, body: [] }, { referenceId: 'newContact', httpStatusCode: 400, body: [] }] }))
    assert_raises(SalesforceClient::Rejected) { client.create_account_and_contact(@form) }
    assert_equal 2, @requests.size
  end

  def test_contact_duplicate_is_reported_as_a_distinct_error
    @responses[1] = Response.new('200', JSON.generate({ compositeResponse: [{ referenceId: 'newAccount', httpStatusCode: 400, body: [{ errorCode: 'PROCESSING_HALTED' }] }, { referenceId: 'newContact', httpStatusCode: 400, body: [{ errorCode: 'DUPLICATES_DETECTED' }] }] }))
    assert_raises(SalesforceClient::DuplicateContact) { client.create_account_and_contact(@form) }
    assert_equal 2, @requests.size
  end

  def test_account_duplicate_does_not_report_a_matching_contact
    @responses[1] = Response.new('200', JSON.generate({ compositeResponse: [{ referenceId: 'newAccount', httpStatusCode: 400, body: [{ errorCode: 'DUPLICATES_DETECTED' }] }, { referenceId: 'newContact', httpStatusCode: 400, body: [{ errorCode: 'PROCESSING_HALTED' }] }] }))
    error = assert_raises(SalesforceClient::Rejected) { client.create_account_and_contact(@form) }
    assert_instance_of SalesforceClient::Rejected, error
  end

  def test_contact_validation_error_remains_a_generic_rejection
    @responses[1] = Response.new('200', JSON.generate({ compositeResponse: [{ referenceId: 'newAccount', httpStatusCode: 400, body: [{ errorCode: 'PROCESSING_HALTED' }] }, { referenceId: 'newContact', httpStatusCode: 400, body: [{ errorCode: 'FIELD_CUSTOM_VALIDATION_EXCEPTION', message: 'DUPLICATES_DETECTED' }] }] }))
    error = assert_raises(SalesforceClient::Rejected) { client.create_account_and_contact(@form) }
    assert_instance_of SalesforceClient::Rejected, error
  end

  def test_timeout_after_authentication_is_not_retried
    @responses[1] = Timeout::Error.new
    assert_raises(SalesforceClient::UnknownOutcome) { client.create_account_and_contact(@form) }
    assert_equal 2, @requests.size
  end

  def test_unexpected_composite_response_is_not_success
    @responses[1] = Response.new('200', '{"compositeResponse":[]}')
    assert_raises(SalesforceClient::UnknownOutcome) { client.create_account_and_contact(@form) }
  end

  private

  def client
    SalesforceClient.new(env: @env, transport: lambda do |uri, request|
      @requests << [uri, request]
      response = @responses.shift
      raise response if response.is_a?(Exception)
      response
    end)
  end

  def composite_success
    { compositeResponse: [
      { referenceId: 'newAccount', httpStatusCode: 201, body: { id: '001000000000001AAA', success: true } },
      { referenceId: 'newContact', httpStatusCode: 201, body: { id: '003000000000001AAA', success: true } }
    ] }
  end
end
