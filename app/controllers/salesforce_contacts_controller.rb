class SalesforceContactsController < ApplicationController
  before_action :require_login
  before_action :load_profile
  class_attribute :client_class, default: SalesforceClient, instance_accessor: false
  helper_method :salesforce_configured?

  def new
    @form = SalesforceContactForm.new(email: @user.email)
  end

  def create
    @form = SalesforceContactForm.new(form_params)
    return render :new, status: :unprocessable_entity unless @form.valid?
    return render_error('salesforce.unavailable', :service_unavailable) unless salesforce_configured?
    retry_after = AuthRateLimit.consume(scope: 'salesforce', client_ip: "user:#{current_user.id}", limit: 3, period: 10.minutes)
    if retry_after
      response.set_header('Retry-After', retry_after.to_s)
      return render_error('salesforce.rate_limited', :too_many_requests)
    end
    self.class.client_class.new.create_account_and_contact(@form)
    redirect_to user_path(@user), notice: t('salesforce.success'), status: :see_other
  rescue SalesforceClient::ConfigurationError
    render_error('salesforce.unavailable', :service_unavailable)
  rescue SalesforceClient::DuplicateContact
    render_error('salesforce.duplicate_contact', :unprocessable_entity)
  rescue SalesforceClient::Rejected
    render_error('salesforce.rejected', :unprocessable_entity)
  rescue SalesforceClient::UnknownOutcome
    render_error('salesforce.unknown_outcome', :bad_gateway)
  end

  private

  def salesforce_configured?
    self.class.client_class.configured?
  end

  def load_profile
    @user = User.find(params[:user_id])
    redirect_to user_path(@user), alert: t('flash.forbidden') unless current_user.id == @user.id || current_user.admin?
  end

  def form_params
    params.require(:salesforce_contact_form).permit(:account_name, :first_name, :last_name, :email, :phone, :job_title, :topic, :message, :confirmation)
  end

  def render_error(key, status)
    flash.now[:alert] = t(key)
    render :new, status: status
  end
end
