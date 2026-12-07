#!/bin/bash

set -e

# Constants
readonly MAX_FQDN_LENGTH_WITH_CERT=64
readonly SHORT_IDENTIFIER_LENGTH=30
readonly MIN_BUCKET_NAME_FOR_TF_STATE_SUFFIX=55

echo "In $0"

if [[ -n "$AWS_SITE_CDN_RESPONSE_HEADERS" && -n "$AWS_SITE_CDN_RESPONSE_HEADERS_POLICY_ID" ]]; then
  echo "::error::aws_site_cdn_response_headers and aws_site_cdn_response_headers_policy_id cannot both be set; one CloudFront cache behavior can use only one response headers policy."
  exit 1
fi

function alpha_only() {
    echo "$1" | tr -cd '[:alpha:]' | tr '[:upper:]' '[:lower:]'
}

function generate_var () {
  if [[ -n "$2" ]];then
    if [[ $(alpha_only "$2") == "true" ]] || [[ $(alpha_only "$2") == "false" ]]; then
      echo "$1 = $(alpha_only $2)"
    else
      echo "$1 = \"$2\""
    fi
  fi
}

function generate_string_var () {
  if [[ -n "$2" ]];then
    printf '%s = ' "$1"
    python3 -c 'import json,sys; print(json.dumps(sys.argv[1]).replace(chr(36)+"{", chr(36)*2+"{").replace(chr(37)+"{", chr(37)*2+"{"))' "$2"
  fi
}

GITHUB_ORG_NAME=$(echo $GITHUB_REPOSITORY | sed 's/\/.*//')
GITHUB_REPO_NAME=$(echo $GITHUB_REPOSITORY | sed 's/^.*\///')

if [ -n "$GITHUB_HEAD_REF" ]; then
  GITHUB_BRANCH_NAME=${GITHUB_HEAD_REF}
else
  GITHUB_BRANCH_NAME=${GITHUB_REF_NAME}
fi

GITHUB_IDENTIFIER="$($GITHUB_ACTION_PATH/scripts/generate_identifier.sh)"
echo "GITHUB_IDENTIFIER: [$GITHUB_IDENTIFIER]"

GITHUB_IDENTIFIER_SS="$($GITHUB_ACTION_PATH/scripts/generate_identifier.sh $SHORT_IDENTIFIER_LENGTH)"
echo "GITHUB_IDENTIFIER SS: [$GITHUB_IDENTIFIER_SS]"

# Moving files, including or excluding hidden ones based on setting
SOURCE_FILES="$GITHUB_WORKSPACE/$AWS_SITE_SOURCE_FOLDER"
EXCLUDE_HIDDEN=""
[[ $(alpha_only "$AWS_SITE_SOURCE_INCLUDE_HIDDEN") != "true" ]] && EXCLUDE_HIDDEN="--exclude=.*"
rsync -av $EXCLUDE_HIDDEN "$SOURCE_FILES/" "${GITHUB_ACTION_PATH}/upload"
SOURCE_FILES="${GITHUB_ACTION_PATH}/upload"

# Generate TF_STATE_BUCKET ID if empty 
if [ -z "${TF_STATE_BUCKET}" ]; then
  #  Add trailing id depending on name length - See AWS S3 bucket naming rules
  if [[ ${#GITHUB_IDENTIFIER} -lt $MIN_BUCKET_NAME_FOR_TF_STATE_SUFFIX ]]; then
    export TF_STATE_BUCKET="${GITHUB_IDENTIFIER}-tf-state"
  else
    export TF_STATE_BUCKET="${GITHUB_IDENTIFIER}-tf"
  fi
fi

# -------------------------------------------------- #
# Generator # 
# Function to generate the variable content based on the fact that it could be empty. 
# This way, we only pass terraform variables that are defined, hence not overwriting terraform defaults. 

# Removes anything from the variable and leave only alpha characters, and lowers them. This is to validate if boolean.
# Fixed values - Values that are hardcoded or come from other variables.

app_org_name="app_org_name = \"${GITHUB_ORG_NAME}\""
app_repo_name="app_repo_name = \"${GITHUB_REPO_NAME}\""
app_branch_name="app_branch_name = \"${GITHUB_BRANCH_NAME}\""
aws_resource_identifier="aws_resource_identifier = \"${GITHUB_IDENTIFIER}\""
aws_resource_identifier_supershort="aws_resource_identifier_supershort = \"${GITHUB_IDENTIFIER_SS}\""

aws_r53_sub_domain_name=
if [ -n "${AWS_R53_SUB_DOMAIN_NAME}" ]; then
  aws_r53_sub_domain_name="aws_r53_sub_domain_name = \"${AWS_R53_SUB_DOMAIN_NAME}\""
  concatenated_string="${AWS_R53_SUB_DOMAIN_NAME}.${AWS_R53_DOMAIN_NAME}"
  if [ ${#concatenated_string} -gt $MAX_FQDN_LENGTH_WITH_CERT ] && [[ $(alpha_only "$AWS_R53_CREATE_SUB_CERT") == "true" ]] ; then
    echo "::error::Length of FQDN exceeds ${MAX_FQDN_LENGTH_WITH_CERT} characters: ${concatenated_string} (${#concatenated_string} characters)"
    echo "::error::Reduce the length of the FQDN, use a root domain cert with a wildcard, or define one through the aws_r53_cert_arn input."
    exit 64
  fi
else
  concatenated_string="${GITHUB_IDENTIFIER}.${AWS_R53_DOMAIN_NAME}"
  if [ ${#concatenated_string} -gt $MAX_FQDN_LENGTH_WITH_CERT ] && [[ $(alpha_only "$AWS_R53_CREATE_SUB_CERT") == "true" ]] ; then
      aws_r53_sub_domain_name="aws_r53_sub_domain_name = \"${GITHUB_IDENTIFIER_SS}\""
  else
      aws_r53_sub_domain_name="aws_r53_sub_domain_name = \"${GITHUB_IDENTIFIER}\""
  fi
fi

aws_tf_state_bucket=$(generate_var aws_tf_state_bucket $TF_STATE_BUCKET)
#-- AWS Specific --#
aws_additional_tags=$(generate_var aws_additional_tags $AWS_ADDITIONAL_TAGS)
aws_default_region=$(generate_var aws_default_region $AWS_DEFAULT_REGION)
#aws_site_source_folder=$(generate_var aws_site_source_folder $AWS_SITE_SOURCE_FOLDER)
aws_site_source_folder="aws_site_source_folder = \"${SOURCE_FILES}\""
aws_site_bucket_name=$(generate_var aws_site_bucket_name $AWS_SITE_BUCKET_NAME)
aws_site_cdn_enabled=$(generate_var aws_site_cdn_enabled $AWS_SITE_CDN_ENABLED)
aws_site_cdn_aliases=$(generate_var aws_site_cdn_aliases $AWS_SITE_CDN_ALIASES)
aws_site_cdn_custom_error_codes=$(generate_var aws_site_cdn_custom_error_codes $AWS_SITE_CDN_CUSTOM_ERROR_CODES)
aws_site_cdn_response_headers_policy_id=$(generate_var aws_site_cdn_response_headers_policy_id $AWS_SITE_CDN_RESPONSE_HEADERS_POLICY_ID)
aws_site_cdn_response_headers=$(generate_string_var aws_site_cdn_response_headers "$AWS_SITE_CDN_RESPONSE_HEADERS")
aws_site_cdn_min_ttl=$(generate_var aws_site_cdn_min_ttl $AWS_SITE_CDN_MIN_TTL)
aws_site_cdn_default_ttl=$(generate_var aws_site_cdn_default_ttl $AWS_SITE_CDN_DEFAULT_TTL)
aws_site_cdn_max_ttl=$(generate_var aws_site_cdn_max_ttl $AWS_SITE_CDN_MAX_TTL)
aws_site_root_object=$(generate_var aws_site_root_object $AWS_SITE_ROOT_OBJECT)
aws_site_error_document=$(generate_var aws_site_error_document $AWS_SITE_ERROR_DOCUMENT)
aws_r53_domain_name=$(generate_var aws_r53_domain_name $AWS_R53_DOMAIN_NAME)
aws_r53_root_domain_deploy=$(generate_var aws_r53_root_domain_deploy $AWS_R53_ROOT_DOMAIN_DEPLOY)
#aws_r53_enable_cert=$(generate_var aws_r53_enable_cert $AWS_R53_ENABLE_CERT)
aws_r53_enable_cert=$(generate_var aws_r53_enable_cert $AWS_SITE_CDN_ENABLED) # Intentional. Only true if CDN is enabled. 
aws_r53_cert_arn=$(generate_var aws_r53_cert_arn $AWS_R53_CERT_ARN)
aws_r53_create_root_cert=$(generate_var aws_r53_create_root_cert $AWS_R53_CREATE_ROOT_CERT)
aws_r53_create_sub_cert=$(generate_var aws_r53_create_sub_cert $AWS_R53_CREATE_SUB_CERT)

# -------------------------------------------------- #

echo "
$aws_resource_identifier
$aws_resource_identifier_supershort
$aws_additional_tags
$aws_tf_state_bucket
$aws_site_source_folder
$aws_site_bucket_name
$aws_site_cdn_enabled
$aws_site_cdn_aliases
$aws_site_cdn_custom_error_codes
$aws_site_cdn_response_headers_policy_id
$aws_site_cdn_response_headers
$aws_site_cdn_min_ttl
$aws_site_cdn_default_ttl
$aws_site_cdn_max_ttl
$aws_site_root_object
$aws_site_error_document
$aws_r53_domain_name
$aws_r53_sub_domain_name
$aws_r53_root_domain_deploy
$aws_r53_enable_cert
$aws_r53_cert_arn
$aws_r53_create_root_cert
$aws_r53_create_sub_cert
#### The following are not being exposed directly to the end user
$app_repo_name
$app_org_name
$app_branch_name
" > "${GITHUB_ACTION_PATH}/terraform_code/terraform.tfvars"

echo "Creating TF-STATE bucket"
/bin/bash $GITHUB_ACTION_PATH/scripts/check_bucket_name.sh $TF_STATE_BUCKET
/bin/bash $GITHUB_ACTION_PATH/scripts/create_tf_state_bucket.sh 

echo "Creating provider.tf"
/bin/bash $GITHUB_ACTION_PATH/scripts/generate_provider.sh 
