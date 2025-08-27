#!/bin/bash

# Function to create user
function create_user() {
    read -p "Enter username: " username
    echo "You entered: $username"

    if grep -q "^$username:" /etc/passwd; then
        echo "User '$username' already exists!"
        return
    else
        sudo useradd -m "$username"
        sudo passwd "$username"
        echo "New user '$username' added successfully!"
    fi
}

# Function to delete user
function delete_user() {
    read -p "Enter username to delete: " username
    echo "You entered: $username"

    if id "$username" &>/dev/null; then
        sudo userdel -r "$username"
        echo "User '$username' deleted successfully!"
    else
        echo "User '$username' does not exist."
    fi
}

# Function to modify user
function modify_user() {
    read -p "Enter username to modify: " username
    if id "$username" &>/dev/null; then
        echo "User '$username' found!"
        echo "What do you want to modify?"
        echo "  1) Change Username"
        echo "  2) Change Password"
        echo "  3) Change Home Directory"
        echo "  4) Add to Group"
        read choice

        case $choice in
            1)
		cat /etc/passwd
                read -p "Enter new username: " newname
                sudo usermod -l "$newname" "$username"
                sudo mv "/home/$username" "/home/$newname" 2>/dev/null
                sudo usermod -d "/home/$newname" -m "$newname"
                echo "Username changed from $username to $newname"
                ;;
            2)
                sudo passwd "$username"
                echo "Password updated successfully!"
                ;;
            3)
                read -p "Enter new home directory: " newhome
                sudo usermod -d "$newhome" -m "$username"
                echo "Home directory changed to $newhome"
                ;;
            4)
		cat /etc/group
                read -p "Enter group name: " group
                sudo usermod -aG "$group" "$username"
                echo "User '$username' added to group '$group'"
                ;;
            *)
                echo "Invalid choice!"
                ;;
        esac
    else
        echo "User '$username' does not exist."
    fi
}

# Main Menu
echo "-------------------------------------------------------------"
echo "                User Management System"
echo "-------------------------------------------------------------"
echo "Choose below options:"
echo "  1) Add User"
echo "  2) Delete User"
echo "  3) Modify User"
read UserInput

if [ "$UserInput" == "1" ]; then
    	create_user
elif [ "$UserInput" == "2" ]; then
    	delete_user
elif [ "$UserInput" == "3" ]; then
	modify_user
else
    echo "Invalid option. Done nothing."
fi
