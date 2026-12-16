<?php
/*
 * Queue endpoint for the Active Directory worker on DC01 (osTicket's own API can only create tickets).
 *
 *   GET  automation.php                                  approved tickets, ready to run
 *   POST automation.php {"number","step":"claim"}        Approved -> Running, only once
 *   POST automation.php {"number","step":"done|failed","message"}
 *
 * The worker pulls from here, so nothing on this server can reach into the domain controller.
 * Auth is osTicket's API key, which is tied to DC01's IP address.
 */
require 'api.inc.php';

const WORKER_KEY_NOTE = 'ad-worker';
const ACTIONS = array(             // help topic => action
    'Password reset'  => array('reset',   array('ad_username')),
    'Account unlock'  => array('unlock',  array('ad_username')),
    'New hire'        => array('newhire', array('first_name', 'last_name', 'department', 'job_title')),
);

function reply($code, $data) {
    http_response_code($code);
    header('Content-Type: application/json');
    echo json_encode($data);
    exit;
}

function statusId($name) {
    foreach (TicketStatus::objects() as $s)
        if ($s->getName() == $name) return $s->getId();
    reply(500, array('error' => "Status '$name' is missing; run setup.php"));
}

/* The agent who approved the ticket, or null if it was edited after the approval. */
function approver($ticket, $approved) {
    $sql = 'SELECT e.id, e.uid, e.uid_type, e.data FROM '.THREAD_EVENT_TABLE.' e'
         . ' JOIN '.EVENT_TABLE.' n ON n.id = e.event_id'
         . ' WHERE n.name = "edited" AND e.thread_id = '.db_input($ticket->getThreadId())
         . ' ORDER BY e.id DESC LIMIT 1';
    $last = db_fetch_array(db_query($sql));
    $data = $last ? json_decode($last['data'], true) : null;
    if (!$data || ($data['status'] ?? null) != $approved || $last['uid_type'] != 'S')
        return null;
    $staff = Staff::lookup($last['uid']);
    return $staff ? $staff->getUserName() : null;
}

$key = (new ApiController())->requireApiKey();
if (strip_tags($key->getNotes()) !== WORKER_KEY_NOTE)
    reply(403, array('error' => 'This API key is not for the worker'));

$approved = statusId('Approved');
$running  = statusId('Running');

if ($_SERVER['REQUEST_METHOD'] === 'GET') {
    $queue = array();
    foreach (Ticket::objects()->filter(array('status_id' => $approved))->order_by('ticket_id') as $t) {
        $topic = $t->getTopic() ? $t->getTopic()->topic : '';
        $why = null;
        if (!isset(ACTIONS[$topic]))
            $why = 'This type of request is not automated. Please handle it by hand.';
        elseif (!($by = approver($t, $approved)))
            $why = 'The ticket was changed after it was approved. Check it and approve it again.';
        if ($why) {
            $t->logNote('Automation: not run', $why, 'AD worker', false);
            $t->setStatus(1);
            continue;
        }
        list($action, $names) = ACTIONS[$topic];
        $fields = array();
        foreach ($names as $n)
            $fields[$n] = trim((string) $t->getAnswer($n));
        $queue[] = array('number' => $t->getNumber(), 'action' => $action,
                         'approved_by' => $by, 'fields' => $fields);
    }
    reply(200, array('tickets' => $queue));
}

$in = json_decode(file_get_contents('php://input'), true);
$ticket = is_array($in) && is_string($in['number'] ?? null) ? Ticket::lookupByNumber($in['number']) : null;
if (!$ticket)
    reply(404, array('error' => 'No such ticket'));

switch ($in['step'] ?? '') {
case 'claim':
    // One atomic UPDATE: if two workers ask at once, only one gets the ticket.
    db_query('UPDATE '.TICKET_TABLE.' SET status_id='.db_input($running)
        .' WHERE ticket_id='.db_input($ticket->getId()).' AND status_id='.db_input($approved));
    if (db_affected_rows() !== 1)
        reply(409, array('error' => 'Not waiting to run'));
    reply(200, array('ok' => true));
case 'done':
case 'failed':
    if ($ticket->getStatusId() != $running)
        reply(409, array('error' => 'Not running'));
    $ok = $in['step'] === 'done';
    $ticket->logNote($ok ? 'Automation: done' : 'Automation: failed',
        nl2br(Format::htmlchars((string) ($in['message'] ?? ''))), 'AD worker', false);
    $ticket->setStatus($ok ? 2 : 1);      // 2 = Resolved, 1 = Open (back to a person)
    reply(200, array('ok' => true));
}
reply(400, array('error' => 'Unknown step'));
