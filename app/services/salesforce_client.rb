require 'net/http'
require 'json'
require 'uri'
require 'openssl'

class SalesforceClient
  API_VERSION = 'v65.0'.freeze
  RECORD_ID = /\A[a-zA-Z0-9]{15}(?:[a-zA-Z0-9]{3})?\z/
  DOMAIN = /\Ahttps:\/\/[a-z0-9](?:[a-z0-9.-]*[a-z0-9])?\.my\.salesforce\.com\/?\z/i
  Result = Struct.new(:account_id, :contact_id, keyword_init: true)
  class Error < StandardError; end
  class ConfigurationError < Error; end
  class Rejected < Error; end
  class DuplicateContact < Rejected; end
  class UnknownOutcome < Error; end

  def self.configured?(env = ENV)
    env['SALESFORCE_MY_DOMAIN'].to_s.match?(DOMAIN) && %w[SALESFORCE_CLIENT_ID SALESFORCE_CLIENT_SECRET].all? { |key| !env[key].to_s.strip.empty? }
  end

  def initialize(env: ENV, transport: nil)
    raise ConfigurationError unless self.class.configured?(env)
    @domain = env.fetch('SALESFORCE_MY_DOMAIN').delete_suffix('/')
    @client_id = env.fetch('SALESFORCE_CLIENT_ID')
    @client_secret = env.fetch('SALESFORCE_CLIENT_SECRET')
    @transport = transport || method(:send_request)
  end

  def create_account_and_contact(form)
    token = access_token
    request = Net::HTTP::Post.new("/services/data/#{API_VERSION}/composite")
    request['Authorization'] = "Bearer #{token}"
    request['Content-Type'] = 'application/json'
    request['Accept'] = 'application/json'
    request.body = JSON.generate(composite_payload(form))
    response = @transport.call(URI.parse(@domain), request)
    raise UnknownOutcome if response.code.to_i == 408 || response.code.to_i >= 500
    unless response.code.to_i.between?(200, 299)
      log_rejection('composite', response.code.to_i, response.body)
      raise Rejected
    end
    parse_result(response.body)
  rescue IOError, SystemCallError, SocketError, Timeout::Error, Net::ProtocolError, OpenSSL::SSL::SSLError, JSON::ParserError
    raise UnknownOutcome
  end

  private

  def access_token
    request = Net::HTTP::Post.new('/services/oauth2/token')
    request['Accept'] = 'application/json'
    request.set_form_data('grant_type' => 'client_credentials', 'client_id' => @client_id, 'client_secret' => @client_secret)
    response = @transport.call(URI.parse(@domain), request)
    raise ConfigurationError unless response.code.to_i.between?(200, 299)
    data = JSON.parse(response.body)
    token = data.is_a?(Hash) ? data['access_token'] : nil
    raise ConfigurationError unless token.is_a?(String) && token.match?(/\A[^\s[:cntrl:]]+\z/)
    token
  rescue IOError, SystemCallError, SocketError, Timeout::Error, Net::ProtocolError, OpenSSL::SSL::SSLError, JSON::ParserError
    raise ConfigurationError
  end

  def composite_payload(form)
    base = "/services/data/#{API_VERSION}/sobjects"
    { allOrNone: true, compositeRequest: [
      { method: 'POST', url: "#{base}/Account", referenceId: 'newAccount', body: form.account_attributes },
      { method: 'POST', url: "#{base}/Contact", referenceId: 'newContact', body: form.contact_attributes.merge('AccountId' => '@{newAccount.id}') }
    ] }
  end

  def parse_result(body)
    data = JSON.parse(body)
    entries = data.is_a?(Hash) ? data['compositeResponse'] : nil
    raise UnknownOutcome unless entries.is_a?(Array) && entries.size == 2 && entries.all? { |entry| entry.is_a?(Hash) }
    rejected = entries.select { |entry| entry['httpStatusCode'].to_i.between?(400, 499) }
    if rejected.any?
      rejected.each { |entry| log_rejection(entry['referenceId'], entry['httpStatusCode'].to_i, entry['body']) }
      raise DuplicateContact if rejected.any? { |entry| entry['referenceId'] == 'newContact' && error_codes(entry['body']).include?('DUPLICATES_DETECTED') }
      raise Rejected
    end
    raise UnknownOutcome unless entries.all? { |entry| entry['httpStatusCode'] == 201 && entry['body'].is_a?(Hash) && entry['body']['success'] == true && entry['body']['id'].to_s.match?(RECORD_ID) }
    account = entries.find { |entry| entry['referenceId'] == 'newAccount' }
    contact = entries.find { |entry| entry['referenceId'] == 'newContact' }
    raise UnknownOutcome unless account && contact
    Result.new(account_id: account['body']['id'], contact_id: contact['body']['id'])
  end

  def error_codes(body)
    data = body.is_a?(String) ? JSON.parse(body) : body
    errors = data.is_a?(Array) ? data : [data]
    errors.filter_map { |error| error['errorCode'] if error.is_a?(Hash) && error['errorCode'].is_a?(String) && error['errorCode'].match?(/\A[A-Z][A-Z0-9_]{0,100}\z/) }.uniq
  rescue JSON::ParserError
    []
  end

  def log_rejection(reference, status, body)
    codes = error_codes(body)
    operation = %w[composite newAccount newContact].include?(reference) ? reference : 'unknown'
    Rails.logger.warn("Salesforce rejected: operation=#{operation} status=#{status} codes=#{codes.empty? ? 'unknown' : codes.join(',')}")
  end

  def send_request(uri, request)
    http = Net::HTTP.new(uri.host, uri.port, nil)
    http.use_ssl = true
    http.verify_mode = OpenSSL::SSL::VERIFY_PEER
    http.open_timeout = 5
    http.read_timeout = 10
    http.write_timeout = 10
    http.max_retries = 0
    http.request(request)
  end
end
