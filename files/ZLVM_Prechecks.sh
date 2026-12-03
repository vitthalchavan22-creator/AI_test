#!/bin/bash
########################################################################
## $Header:: ZLVM_Prechecks.sh 1.0
## Date Created: Dec 26, 2024
## Version     : 1.0
## Author      : AMOHIT02 (WWID 156010956)
## Revision History:
## Version DD-Mmm-YYYY WWID       Description of change
## 1.0     26-Dec-2023 156010956  Initial version
## Usages :
## ZLVM_Prechecks.sh --help
########################################################################
##--Determine the current working directory--##
cd "$(dirname "$0")"
ScriptDir=$(pwd)
ScriptName=$(basename "$0")

#Set Environment
ScriptVersion=1.0
umask 002
set -a

## Global Variables
LOG_FILE_BASE_LOCATION="/tmp" # Base location for all logs and config files created during this execution
TIMPSTAMP=$(date +"%Y-%m-%d-%H-%M-%S")
HOST=$(hostname)
LOGFILE="${LOG_FILE_BASE_LOCATION}/checks_${HOST}_${TIMPSTAMP}.log" #Actual log file generated during execution 

# Function to show script usage information
function _showusage ()
    {
        _echo "" 
        _echo " This script is intended to be used by SAP LAMA for maintenance activitys"
        _echo " It performs only the checks; No operation is being carried out                                                                                        "
        _echo ""
        _echo " $ScriptName v$ScriptVersion                                                                                 "
        _echo ""
        _echo "Usage : $ScriptName                                                                                          "
        _echo "         [-s|--sapsid]       #SAP SYSTEM SID (mandatory)                                                     "
        _echo "         [-h|--help]                                                                                         "
        _echo "" 
        exit 4
    }

##--Helper functions start--##
# Function to generate a timestamp
function _stamp 
    {
        date +"%Y-%m-%d %H:%M:%S"
    }
# Function to echo messages; adjusts argument based on OS type
function _echo 
    {
		echo -e "$*"
    }
# Function to log messages with a timestamp
function _log 
	{
    	if [ $# -gt 0 ]; then
			_echo "$(_stamp) (INFO) : $@" 2>&1 | tee -a "$LOGFILE"
		else
			_echo "$(_stamp)"
		fi >&2
	}

# Function to log an error message and exit with a given code
function _errorExit 
    {
		local error_message="$1"
        _log " (ERR): ${error_message}"
        _log " (ERR) : ********** An Error has been detected********** "
        exit "$2"
    }


##--Helper functions Ends--##
# Main function to perform pre-implementation checks
function _PreImplementationCheck ()

    {

        local isChecked="NO"
        local hanachecked="NO"
        local appChecked="NO"
        # Function to check for HANA instances
		#function _check_hana_instances()
		#	{	
		#		local dbsid_string=${DBSID}
		#		if [ -d "/hana/shared/${DBSID}" ] && ls /hana/shared | grep -e '^.\{3\}$' | grep "[A-Z]" | grep -q "$dbsid_string"; then
		#			os_system_id=$(echo ${dbsid_string} | tr '[:lower:]' '[:upper:]' )
		#			osAccount=$(echo ${dbsid_string} | tr '[:upper:]' '[:lower:]' )adm
		#			isChecked="YES"
		#			hanachecked="YES"
		#			appChecked="NO"
		#		fi
		#	}
			
		function _check_hana_instances()
			{	
				if [ -d "/hana/shared" ]; then
					for sid in $(find /hana/shared -maxdepth 1 -group sapsys -name "???" -type d -print | sed 's/\/hana\/shared\///g'| grep -v "SUM\|SMD\|tmp\|new\|old" | grep "[A-Z]")
						do 
							os_system_id=$(echo ${sid} | tr '[:lower:]' '[:upper:]' )
							osAccount=$(echo ${sid} | tr '[:upper:]' '[:lower:]' )adm
							isChecked="YES"
							hanachecked="YES"
							appChecked="NO"
							_log "HANA Instance has been detected"
						done	
				fi
			}	
			
			
			
		## Function to check SAP APP instances		
		function _check_app_instances()
			{
				local sapsid_string=${SAPSID}
				if [ -d "/usr/sap/${SAPSID}" ] && ls /usr/sap | grep -e '^.\{3\}$' | grep "[A-Z]" | grep -q "$sapsid_string"; then
				os_system_id=$(echo ${sapsid_string} | tr '[:lower:]' '[:upper:]' )
				osAccount=$(echo ${sapsid_string} | tr '[:upper:]' '[:lower:]' )adm
				isChecked="YES"
				hanachecked="NO"
				appChecked="YES"
				_log "Application Instance has been detected"
			fi
			}
		# Check HANA instances if not yet checked
		#if [[ "${isChecked}" = "NO" || "${hanachecked}" = "YES" ]]; then
		if [ "${isChecked}" = "NO" ] && [ "${hanachecked}" = "NO" ] && [ "${appChecked}" = "NO" ] ;then
			_check_hana_instances && [ $? -eq 0 ] || _errorExit "HANA instance could not be Determined" 1
			
			
		fi
		# Final check for SAP APP instance if HANA instances check didn't set isChecked to YES
		#if [[ "${isChecked}" = "NO" ]]; then
		if [ "${isChecked}" = "NO" ] && [ "${hanachecked}" = "NO" ] && [ "${appChecked}" = "NO" ] ;then
			_check_app_instances [ $? -eq 0 ] || _errorExit "Application instance could not be Determined" 1
			
		fi

		# Determine if sapstartsrv process is running properly
        local sapinstprof_tmp=$(ps -ef | grep "${osAccount}" | grep sapstartsrv | grep -v grep | awk -Fpf= '{print $2}' | sort -u | awk '{print $1}')
		if [ -f "${sapinstprof_tmp}" ]; then
			local sapInstProf=$(ps -ef | grep "${osAccount}" | grep sapstartsrv | grep -v grep | awk -Fpf= '{print $2}' | sort -u | awk '{print $1}')
		else
            _log " (ERROR) : SAP Setup using sapstartsrv could not be detected, please check, if sapstartsrv process is running for ${osAccount} user"
        fi
        local sysName=$(ps -ef | grep "${osAccount}" | grep sapstartsrv | grep -v grep | awk -Fpf= '{print $2}' | awk '{print $1}' | sort -u | awk -F_ '{print $2}')
		local sysNum=${sysName: -2}
        local sysName_prof=$(grep "INSTANCE_NAME " "${sapInstProf}" | grep -v '^[#]' | awk -F= '{print $2}' | tr -d ' ' | sort -u | awk '{print $1}' | tr -d '\r')
		local sysNum_prof=$(grep "SAPSYSTEM " "${sapInstProf}" | grep -v '^[#]' | awk -F= '{print $2}' | tr -d ' ' | sort -u | awk '{print $1}' | tr -d '\r')
        # Detect SAP Instance Name
		if [ "${sysName}" = "${sysName_prof}" ];then
            local sapInstanceName=${sysName}
        else
            local sysName_prof_1=$(grep "INSTANCE_NAME" "${sapInstProf}" | grep -v '^[#]' | awk -F= '{print $2}' | tr -d ' ' | sort -u | awk '{print $1}' | tr -d '\r' | head -1)
			if [ "${sysName}" = "${sysName_prof_1}" ];then
                local sapInstanceName="${sysName}"
            else
                _log " (ERROR) : sapInstanceName could not be detected"

            fi
        fi
		# Detect SAP Instance Number 
        if [ "${sysNum}" = "${sysNum_prof}" ];then
            local sapSystemNumber="${sysNum}"
        else
            local sysNum_prof_1=$(grep "SAPSYSTEM" "${sapInstProf}" | grep -v '^[#]' | awk -F= '{print $2}' | tr -d ' ' | sort -u | awk '{print $1}' | tr -d '\r' | head -1)
			if [ "${sysNum}" = "${sysNum_prof_1}" ];then
                local sapSystemNumber="${sysNum}"
            else
				_log " (ERROR) : sapSystemNumber could not be detected"
            fi
        fi
        local sapVirtualPkg=$(ps -ef | grep "${osAccount}" | grep sapstartsrv | grep -v grep | awk -Fpf= '{print $2}' | awk '{print $1}' | sort -u | awk -F_ '{print $3}')
		#Check if this is DB server 
		# Log information based on whether this is a DB or Application server
        if [ "${hanachecked}" = "YES" ];then
            _log "Virtual hostname            :  ${sapVirtualPkg}"
            _log ""
            _log "ParameterValue rdisp/myname :   $(/usr/sap/hostctrl/exe/sapcontrol -host "${sapVirtualPkg}" -nr "${sapSystemNumber}" -function ParameterValue rdisp/myname | awk 'END { print }')"
            _log ""
            _log "SAP Instance Number         :  ${sapSystemNumber}"
            _log ""
            _log "ParameterValue INSTANCE_NAME :  $(/usr/sap/hostctrl/exe/sapcontrol -host "${sapVirtualPkg}" -nr "${sapSystemNumber}" -function ParameterValue INSTANCE_NAME | awk 'END { print }')"
            _log ""
            _log "HANA version info            : "
            _log ""

			head -11 "/hana/shared/${os_system_id}/HDB${sapSystemNumber}/exe/manifest" 
            _log ""
            _log "SAP Process's running on host ${sapVirtualPkg} using instance no. ${sapSystemNumber} "
            /usr/sap/hostctrl/exe/sapcontrol -host "${sapVirtualPkg}" -nr "${sapSystemNumber}" -function GetProcessList 
            if [ $? -eq 3 ];then
                _log ""
                _log "all processes running correctly on host ${sapVirtualPkg}"
                _log ""
            elif [ $? -eq 4];then
				_log ""
                _log "all processes stopped on host ${sapVirtualPkg}"
                _log ""
			else
                _log ""
                _log " (ERROR) : all processes  are not running correctly, Please check command : /usr/sap/hostctrl/exe/sapcontrol -host "${sapVirtualPkg}" -nr "${sapSystemNumber}" -function GetProcessList"
            fi
                        _log ""
            _log "Attempting to check HANA client Version on host ${sapVirtualPkg}"
            _log ""
            if [ -f "/usr/sap/${os_system_id}/SYS/exe/uc/$_PLATFORM/hdbclient/manifest" ]; then
                local dbClientVersion=$(awk -Ffullversion: '{print $2}' "/usr/sap/${os_system_id}/SYS/exe/uc/$_PLATFORM/hdbclient/manifest" | grep . | tr -d ' ')
				_log "HANA Client version on ${sapVirtualPkg} : ${dbClientVersion}  "
            elif [ -f "/usr/sap/${os_system_id}/hdbclient/manifest" ]; then
                local dbClientVersion=$(awk -Ffullversion: '{print $2}' "/usr/sap/${os_system_id}/hdbclient/manifest" | grep . | tr -d ' ')
				_log "HANA Client version on ${sapVirtualPkg} : ${dbClientVersion}  "
            elif [ -f "/hana/shared/${os_system_id}/hdbclient/manifest" ]; then
                local dbClientVersion=$(awk -Ffullversion: '{print $2}' "/hana/shared/${os_system_id}/hdbclient/manifest" | grep . | tr -d ' ')
				_log "HANA Client version on ${sapVirtualPkg} : ${dbClientVersion}  "
            else
                _log "Hana client could not be found on : ${sapVirtualPkg}" 
    
            fi
            

        #Check if this is Application server
        elif [ "${appChecked}" = "YES" ];then
            _log ""
            _log "Virtual hostname           :  ${sapVirtualPkg} "
       #     _log "SAP Instance Number         :  ${sapSystemNumber} "
       #     _log ""
       #     _log "ParameterValue rdisp/myname :   $(/usr/sap/hostctrl/exe/sapcontrol -host "${sapVirtualPkg}" -nr "${sapSystemNumber}" -function ParameterValue rdisp/myname | awk 'END { print }')"
       #     _log ""
       #     _log "ParameterValue INSTANCE_NAME :  $(/usr/sap/hostctrl/exe/sapcontrol -host "${sapVirtualPkg}" -nr "${sapSystemNumber}" -function ParameterValue INSTANCE_NAME | awk 'END { print }')"
       #     _log ""
            _log "Capture SAP Process's running on host ${sapVirtualPkg} using instance no. ${sapSystemNumber} "
            _log ""
			 /usr/sap/hostctrl/exe/sapcontrol -host "${sapVirtualPkg}" -nr "${sapSystemNumber}" -function GetProcessList 
            if [ $? -eq 3 ];then
                _log ""
                _log "all processes running correctly on host ${sapVirtualPkg}"
                _log ""
				local isabapinstancerunning="YES"
            elif [ $? -eq 4 ];then
				_log ""
                _log "all processes stopped on host ${sapVirtualPkg}"
                _log ""
				local isabapinstancerunning="NO"
			else
                _log " (ERROR) : all processes  are not running correctly, Please check command : /usr/sap/hostctrl/exe/sapcontrol -host "${sapVirtualPkg}" -nr "${sapSystemNumber}" -function GetProcessList"
				local isabapinstancerunning="NO"
            fi
            _log ""
			_log "Capture SAP Kernel Version on host ${sapVirtualPkg} using instance no. ${sapSystemNumber} "
			/usr/sap/hostctrl/exe/sapcontrol -host "${sapVirtualPkg}" -nr "${sapSystemNumber}" -function GetVersionInfo  && [ $? -eq 0 ] || _errorExit "SAP Kernel Version could not be Determined" 1
			_log ""
            _log "Attempting to check HANA client Version on host ${sapVirtualPkg}"
            _log ""
            if [ -f "/usr/sap/${os_system_id}/SYS/exe/uc/$_PLATFORM/manifest" ] && [ "${sapInstanceName:0:4}" != 'ASCS' ] && [ "${sapInstanceName:0:3}" != 'SCS' ]; then
	
                local dbClientVersion=$(awk -Ffullversion: '{print $2}' "/usr/sap/${os_system_id}/SYS/exe/uc/$_PLATFORM/manifest" | grep . | tr -d ' ')
                _log "HANA Client version on ${sapVirtualPkg} : ${dbClientVersion}  "
				isabappasinstance="YES"
				isascsinstance="NO"
			elif [ -f "/usr/sap/${os_system_id}/hdbclient/manifest" ] && [ "${sapInstanceName:0:4}" != 'ASCS' ] && [ "${sapInstanceName:0:3}" != 'SCS' ]; then	
				local dbClientVersion=$(awk -Ffullversion: '{print $2}' "/usr/sap/${os_system_id}/hdbclient/manifest" | grep . | tr -d ' ')
                _log "HANA Client version on ${sapVirtualPkg} : ${dbClientVersion}  "   
				isabappasinstance="YES"
				isascsinstance="NO"			
            
			else
                if [  ${sapInstanceName:0:4} != 'ASCS' ] && [  ${sapInstanceName:0:3} != 'SCS' ];then
                    _log " (ERROR) : No HANA client found on ${sapVirtualPkg}"
					isabappasinstance="NO"
					isascsinstance="YES"	
                else
                    _log "this is ASCS or SCS node, hana client is not expected on host : ${sapVirtualPkg}" 
                fi
            fi
        else
             _log  " (ERROR) : SAP Instance could not be detected" 
        fi
		if [ "${isabappasinstance}" = "YES" ] && [ "${isabapinstancerunning}" = "YES" ];then
			_log "Capture SAP ABAPGetComponentList on host ${sapVirtualPkg} using instance no. ${sapSystemNumber} "
			#local LD_LIBRARY_PATH="/usr/sap/${os_system_id}/SYS/exe/run:/usr/sap/${os_system_id}/SYS/exe/uc/linuxx86_64:/usr/sap/${os_system_id}/hdbclient"
			 #/usr/sap/${os_system_id}/SYS/exe/uc/linuxx86_64/sapcontrol -host "${sapVirtualPkg}" -nr "${sapSystemNumber}" -function ABAPGetComponentList && [ $? -eq 0 ]  || _errorExit "SAP ABAP ComponentList could not be Retrived" 1
			_log ""
		elif [ "${isabappasinstance}" = "YES" ] && [ "${isabapinstancerunning}" = "NO" ];then
			_log "It seems, ABAP Instance is not running, hence ABAP ComponentList Can not be Retrived"
		fi
    }
	
	
	# Function to display general system information

	function _maindisplay ()
    {
#        _log " ::: GENERAL INFORMATION :::"
#        _log "SAP Prechecks Script"
#        _log "Script Version               = ${ScriptVersion}"
#        _log "Running user                 = `who am i | awk '{print $1}'`"
#        _log "Log file used                = ${LOGFILE}"
#        _log " "
#        _log " ::: SYSTEM INFORMATION :::"
#        _log "Hostname                  = `hostname | tr '[:lower:]' '[:upper:]'`"
        _log " "
    }
######################
###################### BEGIN MAIN SCRIPT
######################
# Determine OS type and set formatting
case $(uname) in
Linux)
	NORM="\e[0m"
	BOLD="\e[1m"
;;
*)
	_showusage
;;
esac

# Assigning variables based on input arguments
while :;
do
    case "$1" in
    -h|--help)
        {
            _showusage
        }
    ;;
    -s|--sapsid)
        {
            SAPSID=$(echo "$2" | tr '[:lower:]' '[:upper:]')
            if [ $(echo -n "${SAPSID}" | wc -m) -eq 3 ]; then
				SAPSID=$(echo "$2" | tr '[:lower:]' '[:upper:]')
            else
                printf "\n"
                _echo "${BOLD}${SAPSID} is an invalid. Please enter a valid SAPSID.${NORM}" 
                printf "\n"
                exit 4
            fi
            shift 2

        }
    ;;
    -d|--dbsid)
        {
            DBSID=$(echo "$2" | tr '[:lower:]' '[:upper:]')
            DBSID_ADM=$(echo "${DBSID}" | tr '[:upper:]' '[:lower:]')adm
             if [ $(echo -n "${DBSID}" | wc -m) -eq 3 ]; then
                DBSID=$(echo "$2" | tr '[:lower:]' '[:upper:]')
                DBSID_ADM=$(echo "${DBSID}" | tr '[:upper:]' '[:lower:]')adm
            else
                printf "\n"
                _echo "${BOLD}${DBSID} is an invalid. Please enter a valid Database SID.${NORM}" 
                printf "\n"
                exit 4
            fi
            shift 2
        }
    ;; 
    --)
        {
            shift
            break
        }
    ;;
    -?*)
        {
            _log "ERROR Unknown option : $1!"
            _showusage
        }
    ;;
    *)
        {
            break
        }
    ;;
    esac
done

if [ ! -z ${SAPSID} ];then
#	_maindisplay
#	_log "script has been intiated in Implementation Check mode" 
	_PreImplementationCheck && [ $? -eq 0 ]  || _errorExit "Implementation Check could not be completed on this host, please check ${LOGFILE} for more details" 1	
else
    _showusage
fi
