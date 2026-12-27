#!/usr/bin/env bash
# Deploys santisev.com to AWS (S3 + CloudFront), like Pokus. Uses the "prod" AWS profile unless AWS_PROFILE is set.
#   ./deploy.sh [stack-name]
# Domain defaults to santisev.com (+ www). DOMAIN= ./deploy.sh deploys without it.
# Needs an issued ACM certificate in us-east-1; if there is none, this requests one and
# prints the DNS records to add at Porkbun. Run it again once the certificate is issued.
set -euo pipefail
cd "$(dirname "$0")"
stack="${1:-santisev-home}"
export AWS_PROFILE="${AWS_PROFILE:-prod}" # same account as Pokus
DOMAIN="${DOMAIN-santisev.com}"

cert=""
if [[ -n "$DOMAIN" ]]; then
  find_cert() {
    aws acm list-certificates --region us-east-1 --certificate-statuses "$1" --output text \
      --query "CertificateSummaryList[?DomainName=='$DOMAIN'].CertificateArn | [0]"
  }
  cert="$(find_cert ISSUED)"
  if [[ -z "$cert" || "$cert" == "None" ]]; then
    pending="$(find_cert PENDING_VALIDATION)"
    if [[ -z "$pending" || "$pending" == "None" ]]; then
      pending="$(aws acm request-certificate --region us-east-1 --domain-name "$DOMAIN" \
        --subject-alternative-names "www.$DOMAIN" --validation-method DNS \
        --query CertificateArn --output text)"
      sleep 10 # ACM needs a moment before it lists the validation records
    fi
    echo "Certificate for $DOMAIN is not issued yet. Add these CNAME records at Porkbun:" >&2
    aws acm describe-certificate --region us-east-1 --certificate-arn "$pending" --output text \
      --query "Certificate.DomainValidationOptions[].ResourceRecord.[Name,Value]" | sort -u >&2
    echo "Deploying without the custom domain for now; run ./deploy.sh again once it is issued." >&2
    DOMAIN="" cert=""
  fi
fi

aws cloudformation deploy --template-file template.yaml --stack-name "$stack" \
  --no-fail-on-empty-changeset \
  --parameter-overrides "DomainName=$DOMAIN" "CertificateArn=$cert"

output() {
  aws cloudformation describe-stacks --stack-name "$stack" --output text \
    --query "Stacks[0].Outputs[?OutputKey=='$1'].OutputValue"
}

aws s3 cp index.html "s3://$(output SiteBucket)/index.html" --cache-control no-cache --content-type text/html
aws cloudfront create-invalidation --distribution-id "$(output DistributionId)" --paths '/*' >/dev/null

echo
echo "Live: $(output Url)"
if [[ -n "$DOMAIN" ]]; then
  echo "DNS at Porkbun:"
  echo "  ALIAS  $DOMAIN      -> $(output CdnDomain)   (edit the existing ALIAS)"
  echo "  CNAME  www.$DOMAIN  -> $(output CdnDomain)"
fi
