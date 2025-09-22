#!/bin/bash
set -e

LOG_FILE="$HOME/aws_terraform_nginx.log"
KEY_NAME="avnish-key"
KEY_FILE="$HOME/${KEY_NAME}.pem"
SG_NAME="avnish-sg"

log() {
    echo "$(date '+%Y-%m-%d %H:%M:%S') | $1" | tee -a $LOG_FILE
}

install_awscli() {
    log "Step 1: Checking AWS CLI..."
    if ! command -v aws &> /dev/null; then
        log "AWS CLI not found. Installing AWS CLI v2..."
        sudo apt update -y
        sudo apt install -y unzip curl
        curl "https://awscli.amazonaws.com/awscli-exe-linux-x86_64.zip" -o "awscliv2.zip"
        unzip awscliv2.zip
        sudo ./aws/install
        export PATH=/usr/local/bin:$PATH
        log "AWS CLI installed successfully"
    else
        log "AWS CLI is already installed"
    fi
}

configure_awscli() {
    if ! aws sts get-caller-identity &> /dev/null; then
        log "AWS CLI not configured. Enter your credentials:"
        aws configure
    fi

    REGION=$(aws configure get region)
    if [[ -z "$REGION" ]]; then
        read -p "Enter AWS region (e.g., ap-south-1): " REGION
    fi
    log "Using AWS region: $REGION"
}

create_keypair() {
    log "Step 2: Creating Key Pair..."
    if [[ ! -f "$KEY_FILE" ]]; then
        aws ec2 create-key-pair --key-name $KEY_NAME --query 'KeyMaterial' --output text --region $REGION > $KEY_FILE
        chmod 400 $KEY_FILE
        log "Key pair saved to $KEY_FILE"
    else
        log "Key pair already exists"
    fi
}

create_sg() {
    log "Step 3: Creating Security Group..."
    SG_ID=$(aws ec2 describe-security-groups \
        --filters "Name=group-name,Values=$SG_NAME" \
        --query "SecurityGroups[0].GroupId" --output text --region $REGION)

    if [[ "$SG_ID" == "None" || -z "$SG_ID" ]]; then
        SG_ID=$(aws ec2 create-security-group --group-name $SG_NAME \
            --description "Allow SSH and HTTP" --query 'GroupId' --output text --region $REGION)
        log "Security Group $SG_NAME created with ID $SG_ID"
    else
        log "Security Group already exists: $SG_ID"
    fi

    # Check existing rules in Bash and add if missing
    RULES=$(aws ec2 describe-security-groups --group-ids $SG_ID --region $REGION \
        --query "SecurityGroups[0].IpPermissions" --output json)

    for PORT in 22 80; do
        if ! echo $RULES | grep -q "\"FromPort\": $PORT"; then
            aws ec2 authorize-security-group-ingress --group-id $SG_ID --protocol tcp --port $PORT --cidr 0.0.0.0/0 --region $REGION
            log "Opened port $PORT in Security Group $SG_NAME"
        fi
    done

    log "Security Group $SG_NAME configured to allow SSH and HTTP"
}

launch_terraform_server() {
    log "Step 4: Launching Terraform Server..."
    AMI_ID=$(aws ec2 describe-images --owners amazon \
        --filters "Name=name,Values=ubuntu/images/hvm-ssd/ubuntu-focal-20.04-amd64-server-*" \
        --query 'Images[0].ImageId' --output text --region $REGION)

    INSTANCE_ID=$(aws ec2 run-instances \
        --image-id $AMI_ID \
        --count 1 \
        --instance-type t2.micro \
        --key-name $KEY_NAME \
        --security-group-ids $SG_ID \
        --region $REGION \
        --tag-specifications "ResourceType=instance,Tags=[{Key=Name,Value=Terraform-Server}]" \
        --user-data '#!/bin/bash
            sudo apt update -y
            sudo apt install -y wget unzip
            wget -q https://releases.hashicorp.com/terraform/1.9.2/terraform_1.9.2_linux_amd64.zip
            unzip terraform_1.9.2_linux_amd64.zip
            sudo mv terraform /usr/local/bin/' \
        --query 'Instances[0].InstanceId' --output text)

    log "Waiting for Terraform Server to be running..."
    aws ec2 wait instance-running --instance-ids $INSTANCE_ID --region $REGION

    PUBLIC_IP=$(aws ec2 describe-instances --instance-ids $INSTANCE_ID \
        --query 'Reservations[0].Instances[0].PublicIpAddress' --output text --region $REGION)
    log "Terraform Server running at: $PUBLIC_IP"
}

launch_nginx_server() {
    log "Step 5: Launching NGINX Server..."
    AMI_ID=$(aws ec2 describe-images --owners amazon \
        --filters "Name=name,Values=ubuntu/images/hvm-ssd/ubuntu-focal-20.04-amd64-server-*" \
        --query 'Images[0].ImageId' --output text --region $REGION)

    NGINX_ID=$(aws ec2 run-instances \
        --image-id $AMI_ID \
        --count 1 \
        --instance-type t2.micro \
        --key-name $KEY_NAME \
        --security-group-ids $SG_ID \
        --region $REGION \
        --tag-specifications "ResourceType=instance,Tags=[{Key=Name,Value=NGINX-Server}]" \
        --user-data '#!/bin/bash
            sudo apt update -y
            sudo apt install -y nginx
            echo "<h1>Hello from Automated NGINX!</h1>" | sudo tee /var/www/html/index.html
            sudo systemctl enable nginx
            sudo systemctl start nginx' \
        --query 'Instances[0].InstanceId' --output text)

    log "Waiting for NGINX Server to be running..."
    aws ec2 wait instance-running --instance-ids $NGINX_ID --region $REGION

    NGINX_IP=$(aws ec2 describe-instances --instance-ids $NGINX_ID \
        --query 'Reservations[0].Instances[0].PublicIpAddress' --output text --region $REGION)
    log "NGINX Server running at: $NGINX_IP"

    # Wait for port 80
    log "Waiting for NGINX to accept connections..."
    for i in {1..30}; do
        if curl -s http://$NGINX_IP > /dev/null; then
            log "NGINX is reachable at http://$NGINX_IP"
            curl http://$NGINX_IP
            return
        else
            sleep 5
        fi
    done
    log "NGINX not reachable after waiting"
}

cleanup() {
    log "Starting cleanup..."
    INSTANCE_IDS=$(aws ec2 describe-instances \
        --filters "Name=tag:Name,Values=Terraform-Server,NGINX-Server" \
        --query 'Reservations[].Instances[].InstanceId' --output text --region $REGION)

    if [[ -n "$INSTANCE_IDS" ]]; then
        aws ec2 terminate-instances --instance-ids $INSTANCE_IDS --region $REGION
        aws ec2 wait instance-terminated --instance-ids $INSTANCE_IDS --region $REGION
        log "EC2 instances terminated"
    fi

    SG_ID=$(aws ec2 describe-security-groups \
        --filters "Name=group-name,Values=$SG_NAME" \
        --query "SecurityGroups[0].GroupId" --output text --region $REGION)
    if [[ "$SG_ID" != "None" && -n "$SG_ID" ]]; then
        aws ec2 delete-security-group --group-id $SG_ID --region $REGION || true
        log "Security Group $SG_NAME deleted"
    fi

    aws ec2 delete-key-pair --key-name $KEY_NAME --region $REGION || true
    if [[ -f "$KEY_FILE" ]]; then
        rm -f "$KEY_FILE"
        log "Local key file deleted"
    fi
    log "Cleanup finished!"
}

# ---------------- Main ----------------
read -p "Do you want to run setup or cleanup? (setup/cleanup): " ACTION
case $ACTION in
    setup)
        install_awscli
        configure_awscli
        create_keypair
        create_sg
        launch_terraform_server
        launch_nginx_server
        ;;
    cleanup)
        install_awscli
        configure_awscli
        cleanup
        ;;
    *)
        echo "Invalid option. Choose setup or cleanup."
        exit 1
        ;;
esac
