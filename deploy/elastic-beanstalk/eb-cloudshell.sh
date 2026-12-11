#!/usr/bin/env bash
# ============================================================
#  ERP Gastronómico — Despliegue en AWS Elastic Beanstalk (Alumno 4)
#  Se ejecuta en AWS CloudShell (us-east-1), junto al .zip generado por empaquetar.sh.
#
#    source eb-cloudshell.sh
#    roles        # rol de servicio y perfil de instancia EC2 (solo la primera vez)
#    aplicacion   # aplicación "erp-gastronomico" y versión desde el .zip
#    secretos     # pide DATABASE_URL, DIRECT_URL y llaves de Supabase SIN mostrarlas
#    entorno      # crea el entorno (instancia única t3.micro, Node.js 22, AL2023)
#    estado       # estado, salud y URL del entorno
#    nueva_version erp-gastronomico-eb-AAAAMMDD-HHMM.zip   # despliega otra versión
#    limpiar      # termina el entorno y borra la aplicación
# ============================================================
export AWS_DEFAULT_REGION=us-east-1
APP=erp-gastronomico
ENVN=erp-gastronomico-prod
CNAME=erp-gastronomico-victor
DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
export S_DB S_DIRECT S_SBURL S_SBKEY
ZIP=$(ls -t "$DIR"/erp-gastronomico-eb-*.zip 2>/dev/null | head -1)

roles(){
  local confianza_ec2='{"Version":"2012-10-17","Statement":[{"Effect":"Allow","Principal":{"Service":"ec2.amazonaws.com"},"Action":"sts:AssumeRole"}]}'
  local confianza_eb='{"Version":"2012-10-17","Statement":[{"Effect":"Allow","Principal":{"Service":"elasticbeanstalk.amazonaws.com"},"Action":"sts:AssumeRole","Condition":{"StringEquals":{"sts:ExternalId":"elasticbeanstalk"}}}]}'
  aws iam get-role --role-name aws-elasticbeanstalk-ec2-role >/dev/null 2>&1 || {
    aws iam create-role --role-name aws-elasticbeanstalk-ec2-role --assume-role-policy-document "$confianza_ec2" >/dev/null
    for p in AWSElasticBeanstalkWebTier AWSElasticBeanstalkMulticontainerDocker AWSElasticBeanstalkWorkerTier; do
      aws iam attach-role-policy --role-name aws-elasticbeanstalk-ec2-role --policy-arn arn:aws:iam::aws:policy/$p; done; }
  aws iam get-instance-profile --instance-profile-name aws-elasticbeanstalk-ec2-role >/dev/null 2>&1 || {
    aws iam create-instance-profile --instance-profile-name aws-elasticbeanstalk-ec2-role >/dev/null
    aws iam add-role-to-instance-profile --instance-profile-name aws-elasticbeanstalk-ec2-role --role-name aws-elasticbeanstalk-ec2-role; }
  aws iam get-role --role-name aws-elasticbeanstalk-service-role >/dev/null 2>&1 || {
    aws iam create-role --role-name aws-elasticbeanstalk-service-role --assume-role-policy-document "$confianza_eb" >/dev/null
    for p in service-role/AWSElasticBeanstalkEnhancedHealth AWSElasticBeanstalkManagedUpdatesCustomerRolePolicy; do
      aws iam attach-role-policy --role-name aws-elasticbeanstalk-service-role --policy-arn arn:aws:iam::aws:policy/$p; done; }
  echo "Roles listos: aws-elasticbeanstalk-service-role y perfil aws-elasticbeanstalk-ec2-role"
}

subir_version(){   # $1 = ruta del zip
  local z=$1 etiqueta; etiqueta=$(basename "$z" .zip)
  BUCKET=$(aws elasticbeanstalk create-storage-location --query S3Bucket --output text)
  aws s3 cp "$z" "s3://$BUCKET/$APP/$etiqueta.zip" --only-show-errors
  aws elasticbeanstalk create-application-version --application-name $APP --version-label "$etiqueta" \
    --description "ERP Gastronómico (API Express + React)" \
    --source-bundle S3Bucket=$BUCKET,S3Key=$APP/$etiqueta.zip --process >/dev/null
  VERSION=$etiqueta; echo "Versión registrada: $VERSION"
}

aplicacion(){
  [ -f "$ZIP" ] || { echo "No encuentro erp-gastronomico-eb-*.zip junto a este script"; return 1; }
  aws elasticbeanstalk describe-applications --application-names $APP --query 'Applications[0].ApplicationName' --output text | grep -q $APP \
    || aws elasticbeanstalk create-application --application-name $APP \
         --description "ERP Gastronómico multi-restaurante (NexOra) — despliegue Alumno 4" >/dev/null
  subir_version "$ZIP"
}

secretos(){
  echo "Pega cada valor y presiona Enter (no se muestra en pantalla)."
  read -rsp "DATABASE_URL (pooler 6543): " S_DB; echo
  read -rsp "DIRECT_URL (5432): " S_DIRECT; echo
  read -rsp "SUPABASE_URL (Enter para omitir): " S_SBURL; echo
  read -rsp "SUPABASE_SECRET_KEY (Enter para omitir): " S_SBKEY; echo
  [ -n "$S_DB" ] && echo "Valores capturados (${#S_DB} y ${#S_DIRECT} caracteres)." || echo "Falta DATABASE_URL"
}

entorno(){
  [ -n "$S_DB" ] || { echo "Ejecuta primero: secretos"; return 1; }
  [ -n "$VERSION" ] || { echo "Ejecuta primero: aplicacion"; return 1; }
  local stack jwt f
  stack=$(aws elasticbeanstalk list-available-solution-stacks \
    --query "SolutionStacks[?contains(@, 'Amazon Linux 2023') && contains(@, 'Node.js 22')] | [0]" --output text)
  echo "Plataforma: $stack"
  aws elasticbeanstalk check-dns-availability --cname-prefix $CNAME --query Available --output text | grep -q True \
    || { echo "El subdominio $CNAME no está disponible"; return 1; }
  jwt=$(openssl rand -hex 48)                      # secreto propio de este despliegue
  f=$(mktemp); chmod 600 "$f"
  python3 - "$f" <<PY
import json, os, sys
e = lambda k, v: {"Namespace": "aws:elasticbeanstalk:application:environment", "OptionName": k, "Value": v}
o = [
  {"Namespace": "aws:elasticbeanstalk:environment", "OptionName": "EnvironmentType", "Value": "SingleInstance"},
  {"Namespace": "aws:elasticbeanstalk:environment", "OptionName": "ServiceRole", "Value": "aws-elasticbeanstalk-service-role"},
  {"Namespace": "aws:autoscaling:launchconfiguration", "OptionName": "IamInstanceProfile", "Value": "aws-elasticbeanstalk-ec2-role"},
  {"Namespace": "aws:ec2:instances", "OptionName": "InstanceTypes", "Value": "t3.micro"},
  {"Namespace": "aws:autoscaling:asg", "OptionName": "MinSize", "Value": "1"},
  {"Namespace": "aws:autoscaling:asg", "OptionName": "MaxSize", "Value": "1"},
  {"Namespace": "aws:elasticbeanstalk:healthreporting:system", "OptionName": "SystemType", "Value": "enhanced"},
  {"Namespace": "aws:elasticbeanstalk:cloudwatch:logs", "OptionName": "StreamLogs", "Value": "true"},
  {"Namespace": "aws:elasticbeanstalk:cloudwatch:logs", "OptionName": "RetentionInDays", "Value": "7"},
  {"Namespace": "aws:elasticbeanstalk:managedactions", "OptionName": "ManagedActionsEnabled", "Value": "false"},
  e("NODE_ENV", "production"), e("JWT_EXPIRES_IN", "8h"), e("BCRYPT_SALT_ROUNDS", "10"), e("TRUST_PROXY", "1"),
  e("CORS_ORIGIN", "http://$CNAME.us-east-1.elasticbeanstalk.com"),
  e("DATABASE_URL", os.environ["S_DB"]), e("DIRECT_URL", os.environ["S_DIRECT"]), e("JWT_SECRET", "$jwt"),
]
if os.environ.get("S_SBURL") and os.environ.get("S_SBKEY"):
  o += [e("SUPABASE_URL", os.environ["S_SBURL"]), e("SUPABASE_SECRET_KEY", os.environ["S_SBKEY"])]
json.dump(o, open(sys.argv[1], "w"))
PY
  aws elasticbeanstalk create-environment --application-name $APP --environment-name $ENVN \
    --cname-prefix $CNAME --solution-stack-name "$stack" --version-label "$VERSION" \
    --tags Key=Proyecto,Value=ERP-Gastronomico Key=Alumno,Value=4 \
    --option-settings file://"$f" --query '[EnvironmentName,Status,CNAME]' --output text
  rm -f "$f"
  echo "Creando entorno (5–8 min). Revisa con: estado"
}

estado(){
  aws elasticbeanstalk describe-environments --application-name $APP --environment-names $ENVN \
    --query 'Environments[0].[Status,Health,HealthStatus,VersionLabel,CNAME]' --output text
  aws elasticbeanstalk describe-events --application-name $APP --environment-name $ENVN --max-items 6 \
    --query 'Events[].[EventDate,Severity,Message]' --output text
}

nueva_version(){
  subir_version "${1:-$ZIP}" && aws elasticbeanstalk update-environment --environment-name $ENVN \
    --version-label "$VERSION" --query '[Status,VersionLabel]' --output text
}

limpiar(){
  aws elasticbeanstalk terminate-environment --environment-name $ENVN --query Status --output text
  aws elasticbeanstalk wait environment-terminated --environment-names $ENVN
  aws elasticbeanstalk delete-application --application-name $APP --terminate-env-by-force
  echo "Entorno y aplicación eliminados."
}
