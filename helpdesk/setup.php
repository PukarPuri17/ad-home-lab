<?php
/*
 * Installs osTicket and creates the lab's statuses, request forms and worker key.
 * Run inside the app container: php /opt/helpdesk/setup.php. Safe to run again.
 */
if (PHP_SAPI !== 'cli') exit;
error_reporting(E_ERROR | E_PARSE);
$_SERVER += array('REMOTE_ADDR' => '127.0.0.1', 'HTTP_HOST' => 'helpdesk.pukarlab.local', 'HTTPS' => 'on');
$config = '/config/ost-config.php';

if (!file_exists($config) || strpos(file_get_contents($config), "'OSTINSTALLED',TRUE") === false) {
    copy('/usr/local/share/ost-sampleconfig.php', $config);
    chdir('/var/www/html/setup');
    require 'setup.inc.php';
    require_once INC_DIR.'class.installer.php';
    $installer = new Installer($config);
    $ok = $installer->install(array(
        'name' => 'PukarLab IT Help Desk', 'helpdesk_url' => 'https://helpdesk.pukarlab.local/',
        'email' => 'helpdesk@pukarlab.local', 'fname' => 'Pukar', 'lname' => 'Puri',
        'admin_email' => getenv('ADMIN_EMAIL'), 'username' => 'pukarpuri',
        'passwd' => getenv('ADMIN_PASSWORD'), 'passwd2' => getenv('ADMIN_PASSWORD'),
        'prefix' => 'ost_', 'dbhost' => 'db', 'dbname' => 'osticket', 'dbuser' => 'osticket',
        'dbpass' => getenv('DB_PASSWORD'), 'timezone' => 'America/Chicago', 'lang_id' => 'en_US'));
    if (!$ok) { fwrite(STDERR, print_r($installer->getErrors(), true)); exit(1); }
    chown($config, 'www-data'); chmod($config, 0440);
    echo "osTicket installed\n";
    passthru('php '.escapeshellarg(__FILE__), $rc);    // second pass in a clean process
    exit($rc);
}

chdir('/var/www/html');
require 'main.inc.php';
require_once INCLUDE_DIR.'class.api.php';
require_once INCLUDE_DIR.'class.dynamic_forms.php';

// The lab has no mail server: agents work from the queue, so switch the email alerts off.
foreach (array('ticket_alert_active', 'message_alert_active', 'assigned_alert_active', 'overdue_alert_active') as $alert)
    $cfg->set($alert, 0);

// Statuses. "Approved" is the only thing that starts automation, and only agents can set it.
$sort = 10;
foreach (array('Approved' => 'Identity checked and approved. The AD worker runs it within a minute.',
               'Running'  => 'The AD worker is running this request now.') as $name => $about) {
    if (TicketStatus::objects()->filter(array('name' => $name))->count()) continue;
    $err = false;
    TicketStatus::__create(array('name' => $name, 'state' => 'open', 'mode' => 3, 'flags' => 0,
        'sort' => $sort++, 'properties' => array('description' => $about)), $err);
    echo "status: $name\n";
}

// Request forms
$required = DynamicFormField::FLAG_ENABLED
    | DynamicFormField::FLAG_CLIENT_VIEW | DynamicFormField::FLAG_CLIENT_EDIT | DynamicFormField::FLAG_CLIENT_REQUIRED
    | DynamicFormField::FLAG_AGENT_VIEW | DynamicFormField::FLAG_AGENT_EDIT | DynamicFormField::FLAG_AGENT_REQUIRED;
$text = function ($name, $label, $regex, $error, $hint = '') use ($required) {
    return array('type' => 'text', 'name' => $name, 'label' => $label, 'hint' => $hint, 'flags' => $required,
        'configuration' => array('size' => 30, 'length' => 40, 'validator' => 'regex',
                                 'regex' => $regex, 'validator-error' => $error));
};
$username = $text('ad_username', 'Windows username', '/^[a-z][a-z0-9]{1,19}$/i',
    'Letters and numbers only, for example lpetrov', 'First initial and last name, for example lpetrov');
$person = "/^\\p{L}[\\p{L}' -]{0,30}$/u";
$topics = array(
    'Password reset' => array('Account', array($username)),
    'Account unlock' => array('Account', array($username)),
    'New hire'       => array('New employee', array(
        $text('first_name', 'First name', $person, 'Letters only'),
        $text('last_name', 'Last name', $person, 'Letters only'),
        array('type' => 'choices', 'name' => 'department', 'label' => 'Department', 'flags' => $required,
            'configuration' => array('choices' => "Finance:Finance\nHR:HR\nMarketing:Marketing\nSales:Sales",
                                     'prompt' => 'Choose a department')),
        $text('job_title', 'Job title', "/^\\p{L}[\\p{L}0-9&,' -]{1,39}$/u", 'Letters and numbers only'))),
);
foreach ($topics as $name => list($title, $fields)) {
    if (Topic::getIdByName($name)) continue;
    foreach ($fields as $i => &$f) $f['sort'] = $i + 1;
    unset($f);
    $form = DynamicForm::create(array('title' => "$title ($name)", 'type' => 'G', 'flags' => 1, 'fields' => $fields));
    $errors = array();
    Topic::create(array('topic' => $name))->update(array('topic' => $name, 'dept_id' => 1, 'priority_id' => 2,
        'sla_id' => 1, 'ispublic' => 1, 'status' => 'active', 'forms' => array(2, $form->id)), $errors);
    if ($errors) { fwrite(STDERR, print_r($errors, true)); exit(1); }
    echo "request form: $name\n";
}

// API key for the worker on DC01, printed once
if (!db_num_rows(db_query('SELECT id FROM '.API_KEY_TABLE." WHERE notes='ad-worker'"))) {
    $errors = array();
    $id = API::add(array('ipaddr' => '10.0.2.10', 'isactive' => 1, 'can_create_tickets' => 0,
                         'can_exec_cron' => 0, 'notes' => 'ad-worker'), $errors);
    echo 'worker-key: '.API::lookup($id)->getKey()."\n";
}
echo "setup complete\n";
